-- Legacy 0.3.3 local workspace import; never overwrite existing canonical rows.
BEGIN;
CREATE TABLE ravdic_shared_route_private.workspace_import_batches(
 user_id uuid NOT NULL REFERENCES ravdic_shared_route_private.workspace_heads(user_id) ON DELETE CASCADE,
 source_namespace uuid NOT NULL,kind text NOT NULL CHECK(kind IN('projects','tasks')),
 payload_digest bytea NOT NULL,backup_digest bytea NOT NULL,mutation_id uuid NOT NULL,applied_revision bigint NOT NULL CHECK(applied_revision>0),
 project_count integer NOT NULL CHECK(project_count>=0),task_count integer NOT NULL CHECK(task_count>=0),
 PRIMARY KEY(user_id,source_namespace,kind),UNIQUE(user_id,kind,payload_digest)
);
CREATE TABLE ravdic_shared_route_private.workspace_import_map(
 user_id uuid NOT NULL,source_namespace uuid NOT NULL,kind text NOT NULL,
 entity_kind text NOT NULL CHECK(entity_kind IN('project','project_task','task')),
 local_id text NOT NULL CHECK(length(local_id) BETWEEN 1 AND 160),target_id uuid NOT NULL,
 PRIMARY KEY(user_id,source_namespace,kind,entity_kind,local_id),
 FOREIGN KEY(user_id,source_namespace,kind) REFERENCES ravdic_shared_route_private.workspace_import_batches(user_id,source_namespace,kind) ON DELETE CASCADE
);
ALTER TABLE ravdic_shared_route_private.workspace_import_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.workspace_import_map ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.workspace_import_batches,ravdic_shared_route_private.workspace_import_map FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.ai_shared_workspace_import_v2(p_expected uuid,p_revision bigint,p_mutation uuid,p_source_namespace uuid,p_kind text,p_snapshot text,p_snapshot_sha256 text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE
 u uuid;head ravdic_shared_route_private.workspace_heads%ROWTYPE;receipt ravdic_shared_route_private.workspace_receipts%ROWTYPE;b ravdic_shared_route_private.workspace_import_batches%ROWTYPE;
 payload jsonb;v_payload_digest bytea;backup_digest bytea;dig bytea;p jsonb;t jsonb;local_project text;pid uuid;tid uuid;slot bigint;
 existing_project public.ai_projects%ROWTYPE;row_order bigint;task_order bigint;rev bigint;v_project_count integer:=0;v_task_count integer:=0;current_payload jsonb;project_uuid boolean;cloud_ref boolean;
BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_revision IS NULL OR p_revision<0 OR p_mutation IS NULL OR p_source_namespace IS NULL OR p_kind IS NULL OR p_kind NOT IN('projects','tasks') OR p_snapshot IS NULL OR octet_length(p_snapshot)>900000 OR p_snapshot_sha256 IS NULL OR p_snapshot_sha256!~'^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('state','invalid');END IF;
 backup_digest:=sha256(convert_to(p_snapshot,'UTF8'));
 IF encode(backup_digest,'hex')<>p_snapshot_sha256 THEN RETURN jsonb_build_object('state','backup_mismatch');END IF;
 BEGIN payload:=p_snapshot::jsonb;EXCEPTION WHEN data_exception THEN RETURN jsonb_build_object('state','invalid');END;
 IF NOT coalesce(public.ai_mobile_workspace_payload_valid_v1(p_kind,payload),false) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF p_kind='projects' THEN
  IF jsonb_array_length(payload)=0 THEN RETURN jsonb_build_object('state','empty');END IF;
  FOR p IN SELECT value FROM jsonb_array_elements(payload) LOOP
   IF (p->>'id')!~'^[A-Za-z0-9._:-]{1,128}$' OR NOT ravdic_shared_route_private.workspace_text(p->'name',200,true) THEN RETURN jsonb_build_object('state','invalid');END IF;
   FOR t IN SELECT value FROM jsonb_array_elements(p->'tasks') LOOP
    IF NOT ravdic_shared_route_private.workspace_patch_valid(jsonb_build_object('title',t->'name','done',t->'done','priority',t->'priority','deadline',t->'deadline'),'task') THEN RETURN jsonb_build_object('state','invalid');END IF;
   END LOOP;
  END LOOP;
 ELSE
  IF jsonb_array_length(payload->'names')=0 THEN RETURN jsonb_build_object('state','empty');END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(payload->'names') v WHERE NOT ravdic_shared_route_private.workspace_text(v,200,true)) THEN RETURN jsonb_build_object('state','invalid');END IF;
 END IF;
 v_payload_digest:=sha256(convert_to(payload::text,'UTF8'));
 dig:=sha256(convert_to(jsonb_build_object('action','legacy_import','revision',p_revision,'sourceNamespace',p_source_namespace,'kind',p_kind,'payloadDigest',encode(v_payload_digest,'hex'),'backupDigest',p_snapshot_sha256)::text,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 SELECT * INTO STRICT head FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u FOR UPDATE;
 SELECT * INTO receipt FROM ravdic_shared_route_private.workspace_receipts WHERE user_id=u AND mutation_id=p_mutation;
 IF FOUND AND receipt.digest IS DISTINCT FROM dig THEN RETURN jsonb_build_object('state','request_conflict','revision',head.revision);END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.workspace_import_batches WHERE user_id=u AND source_namespace=p_source_namespace AND kind=p_kind;
 IF FOUND THEN
  IF b.payload_digest IS DISTINCT FROM v_payload_digest THEN RETURN jsonb_build_object('state','source_conflict','revision',head.revision);END IF;
  IF receipt.mutation_id IS NOT NULL AND receipt.applied_revision<>b.applied_revision THEN RETURN jsonb_build_object('state','request_conflict','revision',head.revision);END IF;
  INSERT INTO ravdic_shared_route_private.workspace_receipts VALUES(u,p_mutation,dig,b.applied_revision) ON CONFLICT DO NOTHING;
  RETURN jsonb_build_object('state','replayed','mutationId',p_mutation,'appliedRevision',b.applied_revision,'revision',head.revision,'sourceNamespace',p_source_namespace,'kind',p_kind,'snapshotSha256',p_snapshot_sha256,'projectCount',b.project_count,'taskCount',b.task_count,'payload',ravdic_shared_route_private.workspace_payload(u));
 END IF;
 IF receipt.mutation_id IS NOT NULL THEN RETURN jsonb_build_object('state','request_conflict','revision',head.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_import_batches WHERE user_id=u AND kind=p_kind AND workspace_import_batches.payload_digest=v_payload_digest) THEN RETURN jsonb_build_object('state','possible_duplicate','revision',head.revision);END IF;
 IF head.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',head.revision);END IF;
 IF head.revision>=9007199254740991 THEN RETURN jsonb_build_object('state','capacity');END IF;
 rev:=head.revision+1;
 -- All rows plus mapping, head and receipt are one atomic subtransaction.
 BEGIN
  PERFORM set_config('ravdic.workspace_writer_owner',u::text,true);
  INSERT INTO ravdic_shared_route_private.workspace_import_batches VALUES(u,p_source_namespace,p_kind,v_payload_digest,backup_digest,p_mutation,rev,0,0);
  IF p_kind='projects' THEN
   SELECT coalesce(max(workspace_order),-1)+1 INTO row_order FROM public.ai_projects WHERE user_id=u;
   FOR p IN SELECT value FROM jsonb_array_elements(payload) LOOP
    local_project:=p->>'id';project_uuid:=local_project~'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
    cloud_ref:=local_project~'^cloud-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
    pid:=CASE WHEN project_uuid THEN local_project::uuid WHEN cloud_ref THEN substring(local_project FROM 7)::uuid ELSE gen_random_uuid() END;
    IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id=u AND entity_kind='project' AND entity_id=pid) THEN RAISE EXCEPTION 'workspace_import_identity_conflict' USING ERRCODE='P0001';END IF;
    SELECT * INTO existing_project FROM public.ai_projects WHERE id=pid AND user_id=u FOR UPDATE;
    IF FOUND THEN
     -- Exact existing project identifier may link ONLY with matching fields
     -- and no legacy anonymous task slots. Never infer identity by title.
     IF NOT(project_uuid OR cloud_ref) OR existing_project.name IS DISTINCT FROM p->>'name' OR existing_project.description IS DISTINCT FROM p->>'description' OR existing_project.notes IS DISTINCT FROM p->>'notes' OR existing_project.instructions IS DISTINCT FROM p->>'instructions' OR existing_project.archived IS DISTINCT FROM (p->>'archived')::boolean OR jsonb_array_length(p->'tasks')<>0 THEN RAISE EXCEPTION 'workspace_import_identity_conflict' USING ERRCODE='P0001';END IF;
    ELSE
     IF cloud_ref THEN RAISE EXCEPTION 'workspace_import_identity_conflict' USING ERRCODE='P0001';END IF;
     INSERT INTO public.ai_projects(id,user_id,name,description,notes,instructions,archived,workspace_order)
     VALUES(pid,u,p->>'name',p->>'description',p->>'notes',p->>'instructions',(p->>'archived')::boolean,row_order);
     v_project_count:=v_project_count+1;row_order:=row_order+1;
    END IF;
    INSERT INTO ravdic_shared_route_private.workspace_import_map VALUES(u,p_source_namespace,p_kind,'project',local_project,pid);
    FOR t,slot IN SELECT value,ordinality-1 FROM jsonb_array_elements(p->'tasks') WITH ORDINALITY LOOP
     -- The legacy snapshot has no per-task identifiers. The source namespace
     -- and length-prefixed project ID + original slot identify ONLY this
     -- immutable snapshot, not tasks by mutable title or array index alone.
     tid:=gen_random_uuid();
     INSERT INTO public.ai_tasks(id,user_id,project_id,title,done,priority,deadline,workspace_order)
     VALUES(tid,u,pid,t->>'name',(t->>'done')::boolean,(t->>'priority')::integer,(t->>'deadline')::date,slot);
     INSERT INTO ravdic_shared_route_private.workspace_import_map VALUES(u,p_source_namespace,p_kind,'project_task',length(local_project)::text||':'||local_project||':'||slot::text,tid);
     v_task_count:=v_task_count+1;
    END LOOP;
   END LOOP;
  ELSE
   SELECT coalesce(max(workspace_order),-1)+1 INTO task_order FROM public.ai_tasks WHERE user_id=u AND project_id IS NULL;
   FOR t,slot IN SELECT value,ordinality-1 FROM jsonb_array_elements(payload->'names') WITH ORDINALITY LOOP
    tid:=gen_random_uuid();
    INSERT INTO public.ai_tasks(id,user_id,title,done,workspace_order) VALUES(tid,u,t#>>'{}',(payload->'done') @> jsonb_build_array(slot),task_order+slot);
    INSERT INTO ravdic_shared_route_private.workspace_import_map VALUES(u,p_source_namespace,p_kind,'task','slot:'||slot::text,tid);
    v_task_count:=v_task_count+1;
   END LOOP;
  END IF;
  PERFORM set_config('ravdic.workspace_writer_owner','',true);
  current_payload:=ravdic_shared_route_private.workspace_payload(u);
  IF NOT ravdic_shared_route_private.workspace_payload_bounded(current_payload) THEN RAISE EXCEPTION 'workspace import capacity' USING ERRCODE='22001';END IF;
  UPDATE ravdic_shared_route_private.workspace_import_batches SET project_count=v_project_count,task_count=v_task_count WHERE user_id=u AND source_namespace=p_source_namespace AND kind=p_kind;
  UPDATE ravdic_shared_route_private.workspace_heads SET revision=rev WHERE user_id=u;
  INSERT INTO ravdic_shared_route_private.workspace_receipts VALUES(u,p_mutation,dig,rev);
 EXCEPTION WHEN unique_violation OR foreign_key_violation THEN RETURN jsonb_build_object('state','reference_conflict','revision',head.revision);
 WHEN string_data_right_truncation THEN RETURN jsonb_build_object('state','capacity','revision',head.revision);
 WHEN raise_exception THEN IF SQLERRM='workspace_import_identity_conflict' THEN RETURN jsonb_build_object('state','identity_conflict','revision',head.revision);END IF;RAISE;
 END;
 RETURN jsonb_build_object('state','saved','mutationId',p_mutation,'appliedRevision',rev,'revision',rev,'sourceNamespace',p_source_namespace,'kind',p_kind,'snapshotSha256',p_snapshot_sha256,'projectCount',v_project_count,'taskCount',v_task_count,'payload',current_payload);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_workspace_import_v2(uuid,bigint,uuid,uuid,text,text,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_workspace_import_v2(uuid,bigint,uuid,uuid,text,text,text,boolean) TO authenticated;
COMMIT;
