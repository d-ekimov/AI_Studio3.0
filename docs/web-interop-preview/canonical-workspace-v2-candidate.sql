-- Additive, default-disabled shared workspace on existing web project/task rows.
-- No data copying, no production activation. Explicit enrollment after backup.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN workspace_ready boolean NOT NULL DEFAULT false;
ALTER TABLE public.ai_projects ADD COLUMN notes text NOT NULL DEFAULT '',ADD COLUMN instructions text NOT NULL DEFAULT '',ADD COLUMN archived boolean NOT NULL DEFAULT false,ADD COLUMN workspace_order bigint;
ALTER TABLE public.ai_tasks ADD COLUMN priority integer NOT NULL DEFAULT 1 CHECK(priority BETWEEN 0 AND 3),ADD COLUMN deadline date,ADD COLUMN workspace_order bigint;
CREATE INDEX ai_workspace_projects_order ON public.ai_projects(user_id,workspace_order,created_at,id);
CREATE INDEX ai_workspace_tasks_order ON public.ai_tasks(user_id,project_id,workspace_order,created_at,id);
CREATE TABLE ravdic_shared_route_private.workspace_heads(user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,revision bigint NOT NULL DEFAULT 0 CHECK(revision BETWEEN 0 AND 9007199254740991),activated_at timestamptz NOT NULL DEFAULT clock_timestamp());
CREATE TABLE ravdic_shared_route_private.workspace_receipts(user_id uuid NOT NULL REFERENCES ravdic_shared_route_private.workspace_heads(user_id) ON DELETE CASCADE,mutation_id uuid NOT NULL,digest bytea NOT NULL,applied_revision bigint NOT NULL CHECK(applied_revision>0),PRIMARY KEY(user_id,mutation_id));
CREATE TABLE ravdic_shared_route_private.workspace_tombstones(user_id uuid NOT NULL REFERENCES ravdic_shared_route_private.workspace_heads(user_id) ON DELETE CASCADE,entity_kind text NOT NULL CHECK(entity_kind IN('project','task')),entity_id uuid NOT NULL,deleted_revision bigint NOT NULL CHECK(deleted_revision>0),PRIMARY KEY(user_id,entity_kind,entity_id));
ALTER TABLE ravdic_shared_route_private.workspace_heads ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.workspace_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.workspace_tombstones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.workspace_heads,ravdic_shared_route_private.workspace_receipts,ravdic_shared_route_private.workspace_tombstones FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.workspace_sealed(p_user uuid) RETURNS boolean
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_heads WHERE user_id=p_user)
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.workspace_sealed(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.workspace_sealed(uuid) TO authenticated,service_role;
-- Both old writers and enrollment take the identical per-account lock. An
-- enrolled account remains sealed even if the feature is subsequently disabled.
CREATE FUNCTION ravdic_shared_route_private.workspace_legacy_fence() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE a uuid;b uuid;o uuid;BEGIN
 IF TG_OP<>'INSERT' THEN a:=OLD.user_id;END IF;
 IF TG_OP<>'DELETE' THEN b:=NEW.user_id;END IF;
 FOR o IN SELECT DISTINCT v FROM unnest(ARRAY[a,b]) v WHERE v IS NOT NULL ORDER BY v LOOP
  PERFORM pg_advisory_xact_lock(hashtextextended(o::text,318));
  IF ravdic_shared_route_private.workspace_sealed(o) THEN
   IF TG_TABLE_NAME='ai_mobile_workspace_records' THEN
    IF (TG_OP<>'INSERT' AND OLD.kind IN('projects','tasks')) OR (TG_OP<>'DELETE' AND NEW.kind IN('projects','tasks')) THEN RAISE EXCEPTION 'shared workspace requires current client' USING ERRCODE='42501';END IF;
   ELSIF current_user<>'postgres' OR current_setting('ravdic.workspace_writer_owner',true) IS DISTINCT FROM o::text THEN
    RAISE EXCEPTION 'shared workspace requires current route' USING ERRCODE='42501';
   END IF;
  END IF;
 END LOOP;
 IF TG_OP='DELETE' THEN RETURN OLD;ELSE RETURN NEW;END IF;
END $f$;
CREATE TRIGGER ravdic_workspace_project_fence BEFORE INSERT OR UPDATE OR DELETE ON public.ai_projects FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.workspace_legacy_fence();
CREATE TRIGGER ravdic_workspace_task_fence BEFORE INSERT OR UPDATE OR DELETE ON public.ai_tasks FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.workspace_legacy_fence();
CREATE TRIGGER ravdic_workspace_old_mobile_fence BEFORE INSERT OR UPDATE OR DELETE ON public.ai_mobile_workspace_records FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.workspace_legacy_fence();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.workspace_legacy_fence() FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.workspace_payload(p_owner uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT jsonb_build_object('projects',coalesce((SELECT jsonb_agg(jsonb_build_object(
 'id',p.id,'name',p.name,'description',p.description,'notes',p.notes,'instructions',p.instructions,'archived',p.archived,'state',p.state,'icon',p.icon,'color',p.color,'createdAt',p.created_at,'updatedAt',p.updated_at)
 ORDER BY p.workspace_order NULLS LAST,p.created_at DESC,p.id) FROM public.ai_projects p WHERE p.user_id=p_owner),'[]'::jsonb),
 'tasks',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'projectId',t.project_id,'title',t.title,'description',t.description,'tag',t.tag,'done',t.done,'priority',t.priority,'deadline',t.deadline,'createdAt',t.created_at,'updatedAt',t.updated_at)
 ORDER BY t.workspace_order NULLS LAST,t.created_at DESC,t.id) FROM public.ai_tasks t WHERE t.user_id=p_owner),'[]'::jsonb))
$f$;
CREATE FUNCTION ravdic_shared_route_private.workspace_payload_bounded(p jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT jsonb_array_length(p->'projects')<=500 AND jsonb_array_length(p->'tasks')<=10000 AND octet_length(p::text)<=900000
$f$;
CREATE FUNCTION ravdic_shared_route_private.workspace_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.workspace_sealed(u) THEN RAISE EXCEPTION 'shared workspace unavailable' USING ERRCODE='42501';END IF;
 RETURN u;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.workspace_payload(uuid),ravdic_shared_route_private.workspace_payload_bounded(jsonb),ravdic_shared_route_private.workspace_owner(uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ai_shared_workspace_capability_v2(p_expected uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 RETURN jsonb_build_object('version',2,'enabled',ready AND ravdic_shared_route_private.workspace_sealed(u),'sealed',ravdic_shared_route_private.workspace_sealed(u));
END $f$;
CREATE FUNCTION public.ai_shared_workspace_enroll_v2(p_owner uuid,p_session uuid,p_aal text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE ready boolean;p jsonb;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 IF ravdic_shared_route_private.workspace_sealed(p_owner) THEN RETURN jsonb_build_object('state','enrolled');END IF;
 -- No silent import or overwrite of any previous mobile server workspace.
 IF EXISTS(SELECT 1 FROM public.ai_mobile_workspace_records WHERE user_id=p_owner AND kind IN('projects','tasks')) THEN RETURN jsonb_build_object('state','legacy_mobile_review_required');END IF;
 IF EXISTS(SELECT 1 FROM public.ai_tasks t WHERE t.project_id IS NOT NULL AND (t.user_id=p_owner OR EXISTS(SELECT 1 FROM public.ai_projects p WHERE p.id=t.project_id AND p.user_id=p_owner)) AND NOT EXISTS(SELECT 1 FROM public.ai_projects p WHERE p.id=t.project_id AND p.user_id=t.user_id)) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 p:=ravdic_shared_route_private.workspace_payload(p_owner);
 IF NOT ravdic_shared_route_private.workspace_payload_bounded(p) THEN RETURN jsonb_build_object('state','capacity');END IF;
 INSERT INTO ravdic_shared_route_private.workspace_heads(user_id) VALUES(p_owner);
 RETURN jsonb_build_object('state','enrolled');
END $f$;
CREATE FUNCTION public.ai_shared_workspace_read_v2(p_expected uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;rev bigint;p jsonb;BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 SELECT revision INTO STRICT rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u FOR SHARE;
 p:=ravdic_shared_route_private.workspace_payload(u);
 IF NOT ravdic_shared_route_private.workspace_payload_bounded(p) THEN RETURN jsonb_build_object('state','capacity');END IF;
 RETURN jsonb_build_object('state','ready','version',2,'revision',rev,'payload',p);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_workspace_capability_v2(uuid),public.ai_shared_workspace_enroll_v2(uuid,uuid,text,boolean),public.ai_shared_workspace_read_v2(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_workspace_capability_v2(uuid),public.ai_shared_workspace_read_v2(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_workspace_enroll_v2(uuid,uuid,text,boolean) TO service_role;
CREATE FUNCTION ravdic_shared_route_private.workspace_uuid(v jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT coalesce(jsonb_typeof(v)='string' AND (v#>>'{}')~'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',false)
$f$;
CREATE FUNCTION ravdic_shared_route_private.workspace_text(v jsonb,n int,required boolean DEFAULT false) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT coalesce(jsonb_typeof(v)='string' AND length(v#>>'{}')<=n AND (NOT required OR length(btrim(v#>>'{}'))>0),false)
$f$;
CREATE FUNCTION ravdic_shared_route_private.workspace_patch_valid(p jsonb,kind text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $f$
DECLARE k text;v jsonb;BEGIN
 IF jsonb_typeof(p) IS DISTINCT FROM 'object' OR p='{}'::jsonb THEN RETURN false;END IF;
 FOR k,v IN SELECT key,value FROM jsonb_each(p) LOOP
  IF kind='project' THEN
   IF k='name' THEN IF NOT ravdic_shared_route_private.workspace_text(v,200,true) THEN RETURN false;END IF;
   ELSIF k IN('description','notes','instructions') THEN IF NOT ravdic_shared_route_private.workspace_text(v,8000,false) THEN RETURN false;END IF;
   ELSIF k='archived' THEN IF jsonb_typeof(v)<>'boolean' THEN RETURN false;END IF;
   ELSIF k IN('state','icon','color') THEN IF NOT ravdic_shared_route_private.workspace_text(v,80,true) THEN RETURN false;END IF;
   ELSE RETURN false;END IF;
  ELSIF kind='task' THEN
   IF k='title' THEN IF NOT ravdic_shared_route_private.workspace_text(v,200,true) THEN RETURN false;END IF;
   ELSIF k='description' THEN IF NOT ravdic_shared_route_private.workspace_text(v,8000,false) THEN RETURN false;END IF;
   ELSIF k='tag' THEN IF NOT ravdic_shared_route_private.workspace_text(v,80,true) THEN RETURN false;END IF;
   ELSIF k='done' THEN IF jsonb_typeof(v)<>'boolean' THEN RETURN false;END IF;
   ELSIF k='priority' THEN IF jsonb_typeof(v)<>'number' OR v::text!~'^[0-3]$' THEN RETURN false;END IF;
   ELSIF k='deadline' THEN IF v<>'null'::jsonb AND (jsonb_typeof(v)<>'string' OR (v#>>'{}')!~'^\d{4}-\d{2}-\d{2} OR NOT pg_input_is_valid(v#>>'{}','date')) THEN RETURN false;END IF;
   ELSIF k='projectId' THEN IF v<>'null'::jsonb AND NOT ravdic_shared_route_private.workspace_uuid(v) THEN RETURN false;END IF;
   ELSE RETURN false;END IF;
  ELSE RETURN false;END IF;
 END LOOP;
 RETURN true;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.workspace_uuid(jsonb),ravdic_shared_route_private.workspace_text(jsonb,int,boolean),ravdic_shared_route_private.workspace_patch_valid(jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
 OR NOT pg_input_is_valid(v#>>'{}','date')) THEN RETURN false;END IF;
   ELSIF k='projectId' THEN IF v<>'null'::jsonb AND NOT ravdic_shared_route_private.workspace_uuid(v) THEN RETURN false;END IF;
   ELSE RETURN false;END IF;
  ELSE RETURN false;END IF;
 END LOOP;
 RETURN true;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.workspace_uuid(jsonb),ravdic_shared_route_private.workspace_text(jsonb,int,boolean),ravdic_shared_route_private.workspace_patch_valid(jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ai_shared_workspace_apply_v2(p_expected uuid,p_revision bigint,p_mutation uuid,p_op jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;head ravdic_shared_route_private.workspace_heads%ROWTYPE;receipt ravdic_shared_route_private.workspace_receipts%ROWTYPE;operation text;entity uuid;patch jsonb;target uuid;old_project uuid;row_order bigint;dig bytea;p jsonb;rev bigint;ids uuid[];n bigint;kind text;
BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 IF p_revision IS NULL OR p_revision<0 OR p_mutation IS NULL OR jsonb_typeof(p_op) IS DISTINCT FROM 'object' OR octet_length(p_op::text)>900000 OR jsonb_typeof(p_op->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('state','invalid');END IF;
 operation:=p_op->>'action';
 IF operation NOT IN('project_create','project_patch','project_delete','task_create','task_patch','task_delete','task_reorder','project_reorder') THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF operation IN('task_reorder','project_reorder') THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_op) k WHERE NOT k=ANY(CASE WHEN operation='task_reorder' THEN ARRAY['action','projectId','ids'] ELSE ARRAY['action','ids'] END)) OR jsonb_typeof(p_op->'ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p_op->'ids')>10000 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_op->'ids') v WHERE NOT ravdic_shared_route_private.workspace_uuid(v)) THEN RETURN jsonb_build_object('state','invalid');END IF;
  SELECT coalesce(array_agg((v#>>'{}')::uuid ORDER BY ord),'{}'::uuid[]) INTO ids FROM jsonb_array_elements(p_op->'ids') WITH ORDINALITY AS j(v,ord);
  IF cardinality(ids)<>(SELECT count(DISTINCT i) FROM unnest(ids) i) THEN RETURN jsonb_build_object('state','invalid');END IF;
  IF operation='task_reorder' THEN IF NOT p_op?'projectId' OR p_op->'projectId'<>'null'::jsonb AND NOT ravdic_shared_route_private.workspace_uuid(p_op->'projectId') THEN RETURN jsonb_build_object('state','invalid');END IF;target:=(p_op->>'projectId')::uuid;END IF;
 ELSE
  IF NOT ravdic_shared_route_private.workspace_uuid(p_op->'id') THEN RETURN jsonb_build_object('state','invalid');END IF;
  entity:=(p_op->>'id')::uuid;kind:=CASE WHEN operation LIKE 'project_%' THEN 'project' ELSE 'task' END;
  IF operation LIKE '%_delete' THEN
   IF (p_op->'confirmed') IS DISTINCT FROM 'true'::jsonb OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_op) k WHERE k NOT IN('action','id','confirmed')) THEN RETURN jsonb_build_object('state','consent_required');END IF;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_op) k WHERE k NOT IN('action','id','patch')) OR NOT ravdic_shared_route_private.workspace_patch_valid(p_op->'patch',kind) THEN RETURN jsonb_build_object('state','invalid');END IF;
   patch:=p_op->'patch';
   IF operation='project_create' AND NOT patch?'name' OR operation='task_create' AND NOT patch?'title' THEN RETURN jsonb_build_object('state','invalid');END IF;
   IF patch?'projectId' THEN target:=(patch->>'projectId')::uuid;END IF;
  END IF;
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 SELECT * INTO STRICT head FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u FOR UPDATE;
 dig:=sha256(convert_to(jsonb_build_object('revision',p_revision,'op',p_op)::text,'UTF8'));
 SELECT * INTO receipt FROM ravdic_shared_route_private.workspace_receipts WHERE user_id=u AND mutation_id=p_mutation;
 IF FOUND THEN
  IF receipt.digest IS DISTINCT FROM dig THEN RETURN jsonb_build_object('state','request_conflict','revision',head.revision);END IF;
  RETURN jsonb_build_object('state','replayed','mutationId',p_mutation,'appliedRevision',receipt.applied_revision,'revision',head.revision,'payload',ravdic_shared_route_private.workspace_payload(u));
 END IF;
 IF head.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',head.revision);END IF;
 IF head.revision>=9007199254740991 THEN RETURN jsonb_build_object('state','capacity');END IF;
 rev:=head.revision+1;
 IF target IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE user_id=u AND id=target) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF entity IS NOT NULL AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id=u AND entity_kind=kind AND entity_id=entity) THEN RETURN jsonb_build_object('state','gone','revision',head.revision);END IF;
 IF operation='project_create' AND (SELECT count(*) FROM public.ai_projects WHERE user_id=u)>=500 OR operation='task_create' AND (SELECT count(*) FROM public.ai_tasks WHERE user_id=u)>=10000 THEN RETURN jsonb_build_object('state','capacity');END IF;
 IF operation IN('project_patch','project_delete') AND NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE user_id=u AND id=entity) OR operation IN('task_patch','task_delete') AND NOT EXISTS(SELECT 1 FROM public.ai_tasks WHERE user_id=u AND id=entity) THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF operation='project_delete' AND EXISTS(SELECT 1 FROM public.ai_tasks WHERE project_id=entity AND user_id<>u) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF operation='task_reorder' THEN
  SELECT count(*) INTO n FROM public.ai_tasks WHERE user_id=u AND project_id IS NOT DISTINCT FROM target;
  IF cardinality(ids)<>n OR EXISTS(SELECT 1 FROM unnest(ids) i WHERE NOT EXISTS(SELECT 1 FROM public.ai_tasks t WHERE t.user_id=u AND t.id=i AND t.project_id IS NOT DISTINCT FROM target)) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 ELSIF operation='project_reorder' THEN
  SELECT count(*) INTO n FROM public.ai_projects WHERE user_id=u;
  IF cardinality(ids)<>n OR EXISTS(SELECT 1 FROM unnest(ids) i WHERE NOT EXISTS(SELECT 1 FROM public.ai_projects p WHERE p.user_id=u AND p.id=i)) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 END IF;
 BEGIN
  PERFORM set_config('ravdic.workspace_writer_owner',u::text,true);
  IF operation='project_create' THEN
   IF EXISTS(SELECT 1 FROM public.ai_projects WHERE id=entity) THEN RAISE unique_violation;END IF;
   SELECT coalesce(max(workspace_order),-1)+1 INTO row_order FROM public.ai_projects WHERE user_id=u;
   INSERT INTO public.ai_projects(id,user_id,name,description,notes,instructions,archived,state,icon,color,workspace_order)
   VALUES(entity,u,patch->>'name',coalesce(patch->>'description',''),coalesce(patch->>'notes',''),coalesce(patch->>'instructions',''),coalesce((patch->>'archived')::boolean,false),coalesce(patch->>'state','В работе'),coalesce(patch->>'icon','✧'),coalesce(patch->>'color','purple-bg'),row_order);
  ELSIF operation='project_patch' THEN
   UPDATE public.ai_projects p SET name=coalesce(patch->>'name',p.name),description=coalesce(patch->>'description',p.description),notes=coalesce(patch->>'notes',p.notes),instructions=coalesce(patch->>'instructions',p.instructions),archived=coalesce((patch->>'archived')::boolean,p.archived),state=coalesce(patch->>'state',p.state),icon=coalesce(patch->>'icon',p.icon),color=coalesce(patch->>'color',p.color),updated_at=clock_timestamp() WHERE p.user_id=u AND p.id=entity;
  ELSIF operation='project_delete' THEN
   -- Preserve linked task IDs and content, moving them to the personal list.
   SELECT coalesce(max(workspace_order),-1)+1 INTO row_order FROM public.ai_tasks WHERE user_id=u AND project_id IS NULL;
   WITH moved AS (SELECT id,row_number() OVER(ORDER BY workspace_order NULLS LAST,created_at DESC,id)-1 AS slot FROM public.ai_tasks WHERE user_id=u AND project_id=entity)
   UPDATE public.ai_tasks t SET project_id=NULL,workspace_order=row_order+moved.slot,updated_at=clock_timestamp() FROM moved WHERE t.user_id=u AND t.id=moved.id;
   DELETE FROM public.ai_projects WHERE user_id=u AND id=entity;
   INSERT INTO ravdic_shared_route_private.workspace_tombstones VALUES(u,'project',entity,rev);
  ELSIF operation='task_create' THEN
   IF EXISTS(SELECT 1 FROM public.ai_tasks WHERE id=entity) THEN RAISE unique_violation;END IF;
   SELECT coalesce(max(workspace_order),-1)+1 INTO row_order FROM public.ai_tasks WHERE user_id=u AND project_id IS NOT DISTINCT FROM target;
   INSERT INTO public.ai_tasks(id,user_id,project_id,title,description,tag,done,priority,deadline,workspace_order)
   VALUES(entity,u,target,patch->>'title',coalesce(patch->>'description',''),coalesce(patch->>'tag','Новая'),coalesce((patch->>'done')::boolean,false),coalesce((patch->>'priority')::int,1),(patch->>'deadline')::date,row_order);
  ELSIF operation='task_patch' THEN
   SELECT project_id INTO old_project FROM public.ai_tasks WHERE user_id=u AND id=entity FOR UPDATE;
   IF patch?'projectId' AND target IS DISTINCT FROM old_project THEN
    SELECT coalesce(max(workspace_order),-1)+1 INTO row_order FROM public.ai_tasks WHERE user_id=u AND project_id IS NOT DISTINCT FROM target;
   END IF;
   UPDATE public.ai_tasks t SET title=coalesce(patch->>'title',t.title),description=coalesce(patch->>'description',t.description),tag=coalesce(patch->>'tag',t.tag),done=coalesce((patch->>'done')::boolean,t.done),priority=coalesce((patch->>'priority')::int,t.priority),deadline=CASE WHEN patch?'deadline' THEN (patch->>'deadline')::date ELSE t.deadline END,project_id=CASE WHEN patch?'projectId' THEN target ELSE t.project_id END,workspace_order=coalesce(row_order,t.workspace_order),updated_at=clock_timestamp() WHERE t.user_id=u AND t.id=entity;
  ELSIF operation='task_delete' THEN
   DELETE FROM public.ai_tasks WHERE user_id=u AND id=entity;
   INSERT INTO ravdic_shared_route_private.workspace_tombstones VALUES(u,'task',entity,rev);
  ELSIF operation='task_reorder' THEN
   UPDATE public.ai_tasks t SET workspace_order=items.ord-1,updated_at=clock_timestamp() FROM unnest(ids) WITH ORDINALITY items(id,ord) WHERE t.user_id=u AND t.id=items.id AND t.project_id IS NOT DISTINCT FROM target;
  ELSIF operation='project_reorder' THEN
   UPDATE public.ai_projects p SET workspace_order=items.ord-1,updated_at=clock_timestamp() FROM unnest(ids) WITH ORDINALITY items(id,ord) WHERE p.user_id=u AND p.id=items.id;
  END IF;
  PERFORM set_config('ravdic.workspace_writer_owner','',true);
  p:=ravdic_shared_route_private.workspace_payload(u);
  IF NOT ravdic_shared_route_private.workspace_payload_bounded(p) THEN RAISE EXCEPTION 'workspace capacity' USING ERRCODE='22001';END IF;
  UPDATE ravdic_shared_route_private.workspace_heads SET revision=rev WHERE user_id=u;
  INSERT INTO ravdic_shared_route_private.workspace_receipts VALUES(u,p_mutation,dig,rev);
 EXCEPTION WHEN unique_violation OR foreign_key_violation THEN RETURN jsonb_build_object('state','reference_conflict','revision',head.revision);
 WHEN string_data_right_truncation THEN RETURN jsonb_build_object('state','capacity','revision',head.revision);
 END;
 RETURN jsonb_build_object('state','saved','mutationId',p_mutation,'appliedRevision',rev,'revision',rev,'payload',p);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_workspace_apply_v2(uuid,bigint,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_workspace_apply_v2(uuid,bigint,uuid,jsonb) TO authenticated;
COMMIT;
