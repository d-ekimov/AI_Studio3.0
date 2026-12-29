-- Project memory: private explicit user-managed records, no automatic extraction or provider use.
-- Shares canonical workspace CAS so every context-changing edit invalidates stale project selection.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN project_memory_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_shared_route_private.project_memory(
 id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 project_id uuid NOT NULL REFERENCES public.ai_projects(id) ON DELETE CASCADE,
 title text NOT NULL CHECK(length(btrim(title)) BETWEEN 1 AND 200),
 content text NOT NULL CHECK(length(btrim(content)) BETWEEN 1 AND 8000),
 pinned boolean NOT NULL DEFAULT false,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX project_memory_owner_project ON ravdic_shared_route_private.project_memory(user_id,project_id,pinned DESC,created_at,id);
CREATE TABLE ravdic_shared_route_private.project_memory_tombstones(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,id uuid NOT NULL,deleted_revision bigint NOT NULL CHECK(deleted_revision>0),PRIMARY KEY(user_id,id)
);
CREATE TABLE ravdic_shared_route_private.project_memory_receipt_scope(
 user_id uuid NOT NULL,mutation_id uuid NOT NULL,project_id uuid NOT NULL,PRIMARY KEY(user_id,mutation_id),
 FOREIGN KEY(user_id,mutation_id) REFERENCES ravdic_shared_route_private.workspace_receipts(user_id,mutation_id) ON DELETE CASCADE
);
ALTER TABLE ravdic_shared_route_private.project_memory ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.project_memory_tombstones ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.project_memory_receipt_scope ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.project_memory,ravdic_shared_route_private.project_memory_tombstones,ravdic_shared_route_private.project_memory_receipt_scope FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.project_memory_owner(p_expected uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN u:=ravdic_shared_route_private.workspace_owner(p_expected);SELECT project_memory_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;IF NOT ready THEN RAISE EXCEPTION 'project memory unavailable' USING ERRCODE='42501';END IF;RETURN u;END $f$;
CREATE FUNCTION ravdic_shared_route_private.project_memory_payload(p_owner uuid,p_project uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'title',title,'content',content,'pinned',pinned,'createdAt',created_at,'updatedAt',updated_at) ORDER BY pinned DESC,created_at,id),'[]'::jsonb) FROM ravdic_shared_route_private.project_memory WHERE user_id=p_owner AND project_id=p_project
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.project_memory_owner(uuid),ravdic_shared_route_private.project_memory_payload(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ai_shared_project_memory_capability_v1(p_expected uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN u:=ravdic_shared_route_private.workspace_owner(p_expected);SELECT project_memory_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;RETURN jsonb_build_object('version',1,'enabled',ready);END $f$;
CREATE FUNCTION public.ai_shared_project_memory_read_v1(p_expected uuid,p_project uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;rev bigint;data jsonb;BEGIN
 u:=ravdic_shared_route_private.project_memory_owner(p_expected);PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 IF NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE id=p_project AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT revision INTO STRICT rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u;
 data:=ravdic_shared_route_private.project_memory_payload(u,p_project);
 IF jsonb_array_length(data)>100 OR octet_length(data::text)>200000 THEN RETURN jsonb_build_object('state','capacity');END IF;
 RETURN jsonb_build_object('state','ready','projectId',p_project,'revision',rev,'memories',data);
END $f$;
CREATE FUNCTION public.ai_shared_project_memory_receipt_v1(p_expected uuid,p_project uuid,p_mutation uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;rec ravdic_shared_route_private.workspace_receipts%ROWTYPE;r jsonb;BEGIN
 u:=ravdic_shared_route_private.project_memory_owner(p_expected);PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 r:=public.ai_shared_project_memory_read_v1(u,p_project);IF r->>'state'<>'ready' THEN RETURN r;END IF;
 SELECT w.* INTO rec FROM ravdic_shared_route_private.workspace_receipts w JOIN ravdic_shared_route_private.project_memory_receipt_scope s ON s.user_id=w.user_id AND s.mutation_id=w.mutation_id WHERE w.user_id=u AND w.mutation_id=p_mutation AND s.project_id=p_project;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found','mutationId',p_mutation,'revision',r->'revision');END IF;
 RETURN r||jsonb_build_object('state','replayed','mutationId',p_mutation,'appliedRevision',rec.applied_revision);
END $f$;
CREATE FUNCTION public.ai_shared_project_memory_apply_v1(p_expected uuid,p_project uuid,p_revision bigint,p_mutation uuid,p_op jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;head ravdic_shared_route_private.workspace_heads%ROWTYPE;rec ravdic_shared_route_private.workspace_receipts%ROWTYPE;action text;entity uuid;patch jsonb;k text;v jsonb;dig bytea;data jsonb;rev bigint;
BEGIN
 u:=ravdic_shared_route_private.project_memory_owner(p_expected);
 IF p_project IS NULL OR p_revision IS NULL OR p_revision<0 OR p_mutation IS NULL OR jsonb_typeof(p_op) IS DISTINCT FROM 'object' OR octet_length(p_op::text)>20000 OR NOT ravdic_shared_route_private.workspace_uuid(p_op->'id') THEN RETURN jsonb_build_object('state','invalid');END IF;
 action:=p_op->>'action';entity:=(p_op->>'id')::uuid;
 IF action IS NULL OR action NOT IN('create','patch','delete') THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF action='delete' THEN
  IF p_op->'confirmed' IS DISTINCT FROM 'true'::jsonb OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_op) j(key) WHERE j.key NOT IN('action','id','confirmed')) THEN RETURN jsonb_build_object('state','consent_required');END IF;
 ELSE
  patch:=p_op->'patch';
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_op) j(key) WHERE j.key NOT IN('action','id','patch')) OR jsonb_typeof(patch) IS DISTINCT FROM 'object' OR patch='{}'::jsonb THEN RETURN jsonb_build_object('state','invalid');END IF;
  FOR k,v IN SELECT key,value FROM jsonb_each(patch) LOOP
   IF k='title' THEN IF NOT ravdic_shared_route_private.workspace_text(v,200,true) THEN RETURN jsonb_build_object('state','invalid');END IF;
   ELSIF k='content' THEN IF NOT ravdic_shared_route_private.workspace_text(v,8000,true) THEN RETURN jsonb_build_object('state','invalid');END IF;
   ELSIF k='pinned' THEN IF jsonb_typeof(v) IS DISTINCT FROM 'boolean' THEN RETURN jsonb_build_object('state','invalid');END IF;
   ELSE RETURN jsonb_build_object('state','invalid');END IF;
  END LOOP;
  IF action='create' AND (NOT patch?'title' OR NOT patch?'content') THEN RETURN jsonb_build_object('state','invalid');END IF;
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 SELECT * INTO STRICT head FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE id=p_project AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 dig:=sha256(convert_to(jsonb_build_object('kind','project_memory_v1','projectId',p_project,'revision',p_revision,'op',p_op)::text,'UTF8'));
 SELECT * INTO rec FROM ravdic_shared_route_private.workspace_receipts WHERE user_id=u AND mutation_id=p_mutation;
 IF FOUND THEN
  IF rec.digest IS DISTINCT FROM dig OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_memory_receipt_scope WHERE user_id=u AND mutation_id=p_mutation AND project_id=p_project) THEN RETURN jsonb_build_object('state','request_conflict','revision',head.revision);END IF;
  RETURN public.ai_shared_project_memory_receipt_v1(u,p_project,p_mutation);
 END IF;
 IF head.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',head.revision);END IF;
 IF head.revision>=9007199254740991 THEN RETURN jsonb_build_object('state','capacity');END IF;
 rev:=head.revision+1;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_memory_tombstones t WHERE t.user_id=u AND t.id=entity) THEN RETURN jsonb_build_object('state','gone');END IF;
 IF action<>'create' AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_memory m WHERE m.user_id=u AND m.project_id=p_project AND m.id=entity) THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF action='create' AND (SELECT count(*) FROM ravdic_shared_route_private.project_memory WHERE user_id=u AND project_id=p_project)>=100 THEN RETURN jsonb_build_object('state','capacity');END IF;
 BEGIN
  IF action='create' THEN INSERT INTO ravdic_shared_route_private.project_memory(id,user_id,project_id,title,content,pinned)VALUES(entity,u,p_project,patch->>'title',patch->>'content',coalesce((patch->>'pinned')::boolean,false));
  ELSIF action='patch' THEN UPDATE ravdic_shared_route_private.project_memory m SET title=coalesce(patch->>'title',m.title),content=coalesce(patch->>'content',m.content),pinned=coalesce((patch->>'pinned')::boolean,m.pinned),updated_at=clock_timestamp() WHERE m.user_id=u AND m.project_id=p_project AND m.id=entity;
  ELSE
   DELETE FROM ravdic_shared_route_private.project_memory m WHERE m.user_id=u AND m.project_id=p_project AND m.id=entity;
   INSERT INTO ravdic_shared_route_private.project_memory_tombstones VALUES(u,entity,rev);
  END IF;
  data:=ravdic_shared_route_private.project_memory_payload(u,p_project);
  IF octet_length(data::text)>200000 OR jsonb_array_length(data)>100 THEN RAISE EXCEPTION 'project memory capacity' USING ERRCODE='P0002';END IF;
  UPDATE ravdic_shared_route_private.workspace_heads SET revision=rev WHERE user_id=u;
  INSERT INTO ravdic_shared_route_private.workspace_receipts VALUES(u,p_mutation,dig,rev);
  INSERT INTO ravdic_shared_route_private.project_memory_receipt_scope VALUES(u,p_mutation,p_project);
 EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('state','conflict','revision',head.revision);WHEN no_data_found THEN RETURN jsonb_build_object('state','capacity');END;
 RETURN jsonb_build_object('state','saved','projectId',p_project,'revision',rev,'appliedRevision',rev,'mutationId',p_mutation,'memories',data);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_memory_capability_v1(uuid),public.ai_shared_project_memory_read_v1(uuid,uuid),public.ai_shared_project_memory_receipt_v1(uuid,uuid,uuid),public.ai_shared_project_memory_apply_v1(uuid,uuid,bigint,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_memory_capability_v1(uuid),public.ai_shared_project_memory_read_v1(uuid,uuid),public.ai_shared_project_memory_receipt_v1(uuid,uuid,uuid),public.ai_shared_project_memory_apply_v1(uuid,uuid,bigint,uuid,jsonb) TO authenticated;
COMMIT;
