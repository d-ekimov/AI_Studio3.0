-- Isolated proposed v2 task identity lifecycle. Not a production migration.
DO $g$ BEGIN IF current_database()<>'ravdic_workspace_identity_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable socket fixture required';END IF;END $g$;
CREATE SCHEMA task_fixture;
CREATE ROLE task_actor NOLOGIN;
CREATE FUNCTION task_fixture.uid() RETURNS uuid LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $f$;
CREATE TABLE task_fixture.workspace(user_id uuid PRIMARY KEY,revision bigint NOT NULL CHECK(revision>0),mutation_id uuid NOT NULL,payload jsonb NOT NULL);
CREATE TABLE task_fixture.stable_task(user_id uuid NOT NULL REFERENCES task_fixture.workspace(user_id),id uuid NOT NULL,name text,done boolean NOT NULL,slot int,workspace_revision bigint NOT NULL,deleted_revision bigint,
 PRIMARY KEY(user_id,id),UNIQUE(user_id,slot) DEFERRABLE INITIALLY DEFERRED,
 CHECK((deleted_revision IS NULL AND name IS NOT NULL AND slot IS NOT NULL AND slot>=0) OR (deleted_revision IS NOT NULL AND name IS NULL AND slot IS NULL AND done=false)));
-- No raw mutation payload is retained; even deleted task names are removed from the sidecar.
CREATE TABLE task_fixture.mutation_receipt(user_id uuid NOT NULL REFERENCES task_fixture.workspace(user_id),mutation_id uuid NOT NULL,operation_digest text NOT NULL,applied_revision bigint NOT NULL,PRIMARY KEY(user_id,mutation_id));
ALTER TABLE task_fixture.workspace ENABLE ROW LEVEL SECURITY;ALTER TABLE task_fixture.stable_task ENABLE ROW LEVEL SECURITY;ALTER TABLE task_fixture.mutation_receipt ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_workspace ON task_fixture.workspace FOR ALL TO task_actor USING(user_id=(SELECT task_fixture.uid())) WITH CHECK(user_id=(SELECT task_fixture.uid()));
CREATE POLICY own_task ON task_fixture.stable_task FOR ALL TO task_actor USING(user_id=(SELECT task_fixture.uid())) WITH CHECK(user_id=(SELECT task_fixture.uid()));
CREATE POLICY own_receipt ON task_fixture.mutation_receipt FOR ALL TO task_actor USING(user_id=(SELECT task_fixture.uid())) WITH CHECK(user_id=(SELECT task_fixture.uid()));
REVOKE ALL ON SCHEMA task_fixture FROM PUBLIC;GRANT USAGE ON SCHEMA task_fixture TO task_actor;
GRANT SELECT,UPDATE ON task_fixture.workspace TO task_actor;GRANT SELECT,INSERT,UPDATE ON task_fixture.stable_task TO task_actor;GRANT SELECT,INSERT ON task_fixture.mutation_receipt TO task_actor;
CREATE FUNCTION task_fixture.project_payload(p_owner uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$
 SELECT jsonb_build_object('names',coalesce(jsonb_agg(name ORDER BY slot),'[]'::jsonb),'done',coalesce(jsonb_agg(slot ORDER BY slot) FILTER(WHERE done),'[]'::jsonb)) FROM task_fixture.stable_task WHERE user_id=p_owner AND deleted_revision IS NULL
$f$;
CREATE FUNCTION task_fixture.apply_task(p_expected uuid,p_revision bigint,p_mutation uuid,p_op jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE u uuid:=task_fixture.uid(); w task_fixture.workspace%ROWTYPE;r task_fixture.mutation_receipt%ROWTYPE;op text;tid uuid;before_id uuid;name_value text;done_value boolean;ids uuid[];next_ids uuid[];n bigint;new_rev bigint;dig text;projected jsonb;
BEGIN
 IF u IS NULL OR u IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF p_revision IS NULL OR p_revision<1 OR p_mutation IS NULL OR jsonb_typeof(p_op) IS DISTINCT FROM 'object' OR jsonb_typeof(p_op->'action') IS DISTINCT FROM 'string' OR jsonb_typeof(p_op->'id') IS DISTINCT FROM 'string' OR p_op->>'id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('state','invalid');END IF;
 op:=p_op->>'action';tid:=(p_op->>'id')::uuid;
 IF op IN('add','rename') THEN
  IF NOT(p_op ?& ARRAY['action','id','name']) OR p_op-ARRAY['action','id','name']<>'{}'::jsonb OR jsonb_typeof(p_op->'name') IS DISTINCT FROM 'string' OR length(trim(p_op->>'name')) NOT BETWEEN 1 AND 200 THEN RETURN jsonb_build_object('state','invalid');END IF;name_value:=p_op->>'name';
 ELSIF op='set_done' THEN
  IF NOT(p_op ?& ARRAY['action','id','done']) OR p_op-ARRAY['action','id','done']<>'{}'::jsonb OR jsonb_typeof(p_op->'done') IS DISTINCT FROM 'boolean' THEN RETURN jsonb_build_object('state','invalid');END IF;done_value:=(p_op->>'done')::boolean;
 ELSIF op='move' THEN
  IF NOT(p_op ?& ARRAY['action','id','before_id']) OR p_op-ARRAY['action','id','before_id']<>'{}'::jsonb OR (p_op->'before_id'<>'null'::jsonb AND (jsonb_typeof(p_op->'before_id') IS DISTINCT FROM 'string' OR p_op->>'before_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) THEN RETURN jsonb_build_object('state','invalid');END IF;before_id:=(p_op->>'before_id')::uuid;IF before_id=tid THEN RETURN jsonb_build_object('state','invalid');END IF;
 ELSIF op='delete' THEN
  IF p_op-ARRAY['action','id']<>'{}'::jsonb THEN RETURN jsonb_build_object('state','invalid');END IF;
 ELSE RETURN jsonb_build_object('state','invalid');END IF;
 dig:=encode(sha256(convert_to(jsonb_build_object('baseRevision',p_revision,'operation',p_op)::text,'UTF8')),'hex');
 -- Same advisory namespace as the v1 workspace writer; native test, not deployed.
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text||':mobile-workspace:tasks',0));
 SELECT * INTO w FROM task_fixture.workspace WHERE user_id=u FOR UPDATE;IF NOT FOUND THEN RETURN jsonb_build_object('state','missing');END IF;
 SELECT * INTO r FROM task_fixture.mutation_receipt WHERE user_id=u AND mutation_id=p_mutation;
 IF FOUND THEN IF r.operation_digest=dig THEN RETURN jsonb_build_object('state','replayed','appliedRevision',r.applied_revision,'currentRevision',w.revision);END IF;RETURN jsonb_build_object('state','conflict','revision',w.revision);END IF;
 IF w.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',w.revision);END IF;
 SELECT count(*),coalesce(array_agg(id ORDER BY slot),'{}'::uuid[]) INTO n,ids FROM task_fixture.stable_task WHERE user_id=u AND deleted_revision IS NULL;
 IF EXISTS(SELECT 1 FROM task_fixture.stable_task WHERE user_id=u AND deleted_revision IS NULL AND (workspace_revision<>w.revision OR slot>=n)) OR task_fixture.project_payload(u) IS DISTINCT FROM w.payload THEN RETURN jsonb_build_object('state','reconciliation_required','revision',w.revision);END IF;
 new_rev:=w.revision+1;
 IF op='add' THEN
  IF n>=10000 OR EXISTS(SELECT 1 FROM task_fixture.stable_task WHERE user_id=u AND id=tid) THEN RETURN jsonb_build_object('state','conflict','revision',w.revision);END IF;
  INSERT INTO task_fixture.stable_task VALUES(u,tid,name_value,false,n::int,new_rev,NULL);
  ids:=array_append(ids,tid);
 ELSE
  IF NOT tid=ANY(ids) THEN RETURN jsonb_build_object('state','not_found');END IF;
  IF op='rename' THEN UPDATE task_fixture.stable_task SET name=name_value WHERE user_id=u AND id=tid;
  ELSIF op='set_done' THEN UPDATE task_fixture.stable_task SET done=done_value WHERE user_id=u AND id=tid;
  ELSIF op='delete' THEN UPDATE task_fixture.stable_task SET name=NULL,done=false,slot=NULL,workspace_revision=new_rev,deleted_revision=new_rev WHERE user_id=u AND id=tid;ids:=array_remove(ids,tid);
  ELSE
   IF before_id IS NOT NULL AND NOT before_id=ANY(ids) THEN RETURN jsonb_build_object('state','not_found');END IF;
   next_ids:=array_remove(ids,tid);
   IF before_id IS NULL THEN ids:=array_append(next_ids,tid);
   ELSE ids:=coalesce(next_ids[1:array_position(next_ids,before_id)-1],'{}'::uuid[])||ARRAY[tid]||next_ids[array_position(next_ids,before_id):array_length(next_ids,1)];END IF;
  END IF;
 END IF;
 UPDATE task_fixture.stable_task t SET slot=(x.ord-1)::int,workspace_revision=new_rev FROM unnest(ids) WITH ORDINALITY x(id,ord) WHERE t.user_id=u AND t.id=x.id AND t.deleted_revision IS NULL;
 projected:=task_fixture.project_payload(u);
 UPDATE task_fixture.workspace SET revision=new_rev,mutation_id=p_mutation,payload=projected WHERE user_id=u;
 INSERT INTO task_fixture.mutation_receipt VALUES(u,p_mutation,dig,new_rev);
 RETURN jsonb_build_object('state','saved','revision',new_rev,'payload',projected);
END $f$;
REVOKE ALL ON FUNCTION task_fixture.uid(),task_fixture.project_payload(uuid),task_fixture.apply_task(uuid,bigint,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION task_fixture.uid(),task_fixture.project_payload(uuid),task_fixture.apply_task(uuid,bigint,uuid,jsonb) TO task_actor;
INSERT INTO task_fixture.workspace VALUES('10000000-0000-4000-8000-000000000001',1,'20000000-0000-4000-8000-000000000001','{"names":["same","same"],"done":[]}'),('10000000-0000-4000-8000-000000000002',1,'20000000-0000-4000-8000-000000000002','{"names":["other"],"done":[]}');
INSERT INTO task_fixture.stable_task VALUES('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','same',false,0,1,NULL),('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002','same',false,1,1,NULL),('10000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000001','other',false,0,1,NULL);
SET ROLE task_actor;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';b uuid:='10000000-0000-4000-8000-000000000002'; t1 uuid:='30000000-0000-4000-8000-000000000001';t2 uuid:='30000000-0000-4000-8000-000000000002'; m1 uuid:='40000000-0000-4000-8000-000000000001';m2 uuid:='40000000-0000-4000-8000-000000000002';m3 uuid:='40000000-0000-4000-8000-000000000003';m4 uuid:='40000000-0000-4000-8000-000000000004';r jsonb;BEGIN
 r:=task_fixture.apply_task(a,1,m1,jsonb_build_object('action','set_done','id',t2,'done',true));
 IF r->>'revision'<>'2' OR r->'payload'->'done'<>'[1]'::jsonb THEN RAISE EXCEPTION 'distinct same-name task';END IF;
 r:=task_fixture.apply_task(a,2,m2,jsonb_build_object('action','move','id',t2,'before_id',t1));
 IF r->>'revision'<>'3' OR r->'payload'->'done'<>'[0]'::jsonb THEN RAISE EXCEPTION 'move stable done';END IF;
 r:=task_fixture.apply_task(a,3,m3,jsonb_build_object('action','delete','id',t1));
 IF r->>'revision'<>'4' OR r->'payload'<>'{"names":["same"],"done":[0]}'::jsonb OR EXISTS(SELECT 1 FROM task_fixture.stable_task WHERE user_id=a AND id=t1 AND (name IS NOT NULL OR slot IS NOT NULL OR deleted_revision<>4)) THEN RAISE EXCEPTION 'tombstone not minimal';END IF;
 IF task_fixture.apply_task(a,1,m1,jsonb_build_object('action','set_done','id',t2,'done',true))<>jsonb_build_object('state','replayed','appliedRevision',2,'currentRevision',4) THEN RAISE EXCEPTION 'exact old replay'; END IF;
 IF task_fixture.apply_task(a,1,m1,jsonb_build_object('action','set_done','id',t2,'done',false))->>'state'<>'conflict' THEN RAISE EXCEPTION 'mutation reuse'; END IF;
 IF task_fixture.apply_task(a,3,m4,jsonb_build_object('action','rename','id',t2,'name','late'))->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale write'; END IF;
 IF task_fixture.apply_task(a,4,m4,jsonb_build_object('action','add','id',t1,'name','resurrect'))->>'state'<>'conflict' THEN RAISE EXCEPTION 'resurrection'; END IF;
 BEGIN PERFORM task_fixture.apply_task(b,1,m4,jsonb_build_object('action','delete','id',t1));RAISE EXCEPTION 'cross account accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF EXISTS(SELECT 1 FROM task_fixture.stable_task WHERE user_id=b) THEN RAISE EXCEPTION 'foreign rows';END IF;
END $t$;
RESET ROLE;
-- Simulate a legacy v1 writer that advanced only the projection; v2 refuses to guess new identity.
UPDATE task_fixture.workspace SET revision=5,payload='{"names":["same","new old client task"],"done":[0]}' WHERE user_id='10000000-0000-4000-8000-000000000001';
SET ROLE task_actor;
DO $t$ BEGIN IF task_fixture.apply_task('10000000-0000-4000-8000-000000000001',5,'40000000-0000-4000-8000-000000000005','{"action":"rename","id":"30000000-0000-4000-8000-000000000002","name":"unsafe"}')->>'state'<>'reconciliation_required' THEN RAISE EXCEPTION 'legacy writer must block'; END IF; END $t$;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
DO $t$ BEGIN IF task_fixture.project_payload('10000000-0000-4000-8000-000000000002')<>'{"names":["other"],"done":[]}'::jsonb THEN RAISE EXCEPTION 'other account changed';END IF; RAISE NOTICE 'STABLE_TASK_CAS_PASS identical names, move/done, tombstone, replay, stale, v1 divergence, account scope'; END $t$;
RESET ROLE;
