-- Native project-task identity and scoped move, disposable database only.
DO $g$ BEGIN IF current_database()<>'ravdic_workspace_identity_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable socket fixture required';END IF;END $g$;
CREATE TABLE task_fixture.project_workspace(user_id uuid PRIMARY KEY,revision bigint NOT NULL CHECK(revision>0),mutation_id uuid NOT NULL,payload jsonb NOT NULL);
CREATE TABLE task_fixture.project(user_id uuid NOT NULL REFERENCES task_fixture.project_workspace(user_id),id text NOT NULL,slot integer NOT NULL CHECK(slot>=0),name text NOT NULL,description text NOT NULL,notes text NOT NULL,instructions text NOT NULL,archived boolean NOT NULL,PRIMARY KEY(user_id,id),UNIQUE(user_id,slot));
CREATE TABLE task_fixture.project_task(
 user_id uuid NOT NULL REFERENCES task_fixture.project_workspace(user_id),id uuid NOT NULL,project_id text,slot integer,name text,done boolean NOT NULL,priority integer,deadline date,workspace_revision bigint NOT NULL,deleted_revision bigint,
 PRIMARY KEY(user_id,id),FOREIGN KEY(user_id,project_id) REFERENCES task_fixture.project(user_id,id),UNIQUE(user_id,project_id,slot) DEFERRABLE INITIALLY DEFERRED,
 CHECK((deleted_revision IS NULL AND project_id IS NOT NULL AND slot IS NOT NULL AND slot>=0 AND name IS NOT NULL AND priority IS NOT NULL AND priority BETWEEN 0 AND 3) OR (deleted_revision IS NOT NULL AND project_id IS NULL AND slot IS NULL AND name IS NULL AND done=false AND priority IS NULL AND deadline IS NULL)));
CREATE TABLE task_fixture.project_receipt(user_id uuid NOT NULL REFERENCES task_fixture.project_workspace(user_id),mutation_id uuid NOT NULL,operation_digest text NOT NULL,applied_revision bigint NOT NULL,PRIMARY KEY(user_id,mutation_id));
ALTER TABLE task_fixture.project_workspace ENABLE ROW LEVEL SECURITY;ALTER TABLE task_fixture.project ENABLE ROW LEVEL SECURITY;ALTER TABLE task_fixture.project_task ENABLE ROW LEVEL SECURITY;ALTER TABLE task_fixture.project_receipt ENABLE ROW LEVEL SECURITY;
CREATE POLICY project_workspace_scope ON task_fixture.project_workspace FOR ALL TO task_actor USING(user_id=(SELECT task_fixture.uid())) WITH CHECK(user_id=(SELECT task_fixture.uid()));
CREATE POLICY project_scope ON task_fixture.project FOR SELECT TO task_actor USING(user_id=(SELECT task_fixture.uid()));
CREATE POLICY project_task_scope ON task_fixture.project_task FOR ALL TO task_actor USING(user_id=(SELECT task_fixture.uid())) WITH CHECK(user_id=(SELECT task_fixture.uid()));
CREATE POLICY project_receipt_scope ON task_fixture.project_receipt FOR ALL TO task_actor USING(user_id=(SELECT task_fixture.uid())) WITH CHECK(user_id=(SELECT task_fixture.uid()));
GRANT SELECT,UPDATE ON task_fixture.project_workspace,task_fixture.project_task TO task_actor;GRANT SELECT ON task_fixture.project TO task_actor;GRANT SELECT,INSERT ON task_fixture.project_receipt TO task_actor;
CREATE FUNCTION task_fixture.project_list_payload(p_owner uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'description',p.description,'notes',p.notes,'instructions',p.instructions,'archived',p.archived,'tasks',coalesce((SELECT jsonb_agg(jsonb_build_object('name',t.name,'done',t.done,'priority',t.priority,'deadline',t.deadline) ORDER BY t.slot) FROM task_fixture.project_task t WHERE t.user_id=p_owner AND t.project_id=p.id AND t.deleted_revision IS NULL),'[]'::jsonb)) ORDER BY p.slot),'[]'::jsonb)
 FROM task_fixture.project p WHERE p.user_id=p_owner
$f$;
CREATE FUNCTION task_fixture.apply_project_task(p_expected uuid,p_revision bigint,p_mutation uuid,p_op jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE u uuid:=task_fixture.uid();w task_fixture.project_workspace%ROWTYPE;t task_fixture.project_task%ROWTYPE;r task_fixture.project_receipt%ROWTYPE;tid uuid;before_id uuid;op text;dest text;src text;ids uuid[];new_rev bigint;dig text;projected jsonb;done_value boolean;n int;
BEGIN
 IF u IS NULL OR u IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF p_revision IS NULL OR p_revision<1 OR p_mutation IS NULL OR jsonb_typeof(p_op) IS DISTINCT FROM 'object' OR jsonb_typeof(p_op->'action') IS DISTINCT FROM 'string' OR jsonb_typeof(p_op->'id') IS DISTINCT FROM 'string' OR p_op->>'id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('state','invalid'); END IF;
 tid:=(p_op->>'id')::uuid;op:=p_op->>'action';
 IF op='move' THEN
  IF NOT(p_op ?& ARRAY['action','id','projectId','beforeId']) OR p_op-ARRAY['action','id','projectId','beforeId']<>'{}'::jsonb OR jsonb_typeof(p_op->'projectId') IS DISTINCT FROM 'string' OR length(p_op->>'projectId') NOT BETWEEN 1 AND 128 OR (p_op->'beforeId'<>'null'::jsonb AND (jsonb_typeof(p_op->'beforeId') IS DISTINCT FROM 'string' OR p_op->>'beforeId' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) THEN RETURN jsonb_build_object('state','invalid');END IF;
  dest:=p_op->>'projectId';before_id:=(p_op->>'beforeId')::uuid;IF before_id=tid THEN RETURN jsonb_build_object('state','invalid');END IF;
 ELSIF op='set_done' THEN
  IF NOT(p_op ?& ARRAY['action','id','done']) OR p_op-ARRAY['action','id','done']<>'{}'::jsonb OR jsonb_typeof(p_op->'done') IS DISTINCT FROM 'boolean' THEN RETURN jsonb_build_object('state','invalid');END IF;done_value:=(p_op->>'done')::boolean;
 ELSIF op='delete' THEN IF p_op-ARRAY['action','id']<>'{}'::jsonb THEN RETURN jsonb_build_object('state','invalid');END IF;
 ELSE RETURN jsonb_build_object('state','invalid');END IF;
 dig:=encode(sha256(convert_to(jsonb_build_object('baseRevision',p_revision,'operation',p_op)::text,'UTF8')),'hex');
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text||':mobile-workspace:projects',0));
 SELECT * INTO w FROM task_fixture.project_workspace WHERE user_id=u FOR UPDATE;IF NOT FOUND THEN RETURN jsonb_build_object('state','missing');END IF;
 SELECT * INTO r FROM task_fixture.project_receipt WHERE user_id=u AND mutation_id=p_mutation;
 IF FOUND THEN IF r.operation_digest=dig THEN RETURN jsonb_build_object('state','replayed','appliedRevision',r.applied_revision,'currentRevision',w.revision);END IF;RETURN jsonb_build_object('state','conflict','revision',w.revision);END IF;
 IF w.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',w.revision);END IF;
 IF task_fixture.project_list_payload(u) IS DISTINCT FROM w.payload OR EXISTS(SELECT 1 FROM task_fixture.project_task q WHERE q.user_id=u AND q.deleted_revision IS NULL AND q.workspace_revision<>w.revision) OR EXISTS(SELECT 1 FROM (SELECT slot,row_number() OVER(PARTITION BY project_id ORDER BY slot)-1 expected_slot FROM task_fixture.project_task WHERE user_id=u AND deleted_revision IS NULL) s WHERE s.slot<>s.expected_slot) THEN RETURN jsonb_build_object('state','reconciliation_required','revision',w.revision);END IF;
 SELECT * INTO t FROM task_fixture.project_task WHERE user_id=u AND id=tid AND deleted_revision IS NULL;IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 src:=t.project_id;new_rev:=w.revision+1;
 IF op='move' THEN
  IF NOT EXISTS(SELECT 1 FROM task_fixture.project p WHERE p.user_id=u AND p.id=dest) THEN RETURN jsonb_build_object('state','not_found');END IF;
  SELECT coalesce(array_agg(q.id ORDER BY q.slot),'{}'::uuid[]),count(*) INTO ids,n FROM task_fixture.project_task q WHERE q.user_id=u AND q.project_id=dest AND q.deleted_revision IS NULL AND q.id<>tid;
  IF n>=10000 THEN RETURN jsonb_build_object('state','limit');END IF;
  IF before_id IS NOT NULL AND NOT before_id=ANY(ids) THEN RETURN jsonb_build_object('state','not_found');END IF;
  IF before_id IS NULL THEN ids:=array_append(ids,tid);ELSE ids:=coalesce(ids[1:array_position(ids,before_id)-1],'{}'::uuid[])||ARRAY[tid]||ids[array_position(ids,before_id):array_length(ids,1)];END IF;
  UPDATE task_fixture.project_task SET project_id=dest,slot=1000000000 WHERE user_id=u AND id=tid;
  UPDATE task_fixture.project_task q SET slot=(x.ord-1)::int FROM unnest(ids) WITH ORDINALITY x(id,ord) WHERE q.user_id=u AND q.id=x.id AND q.deleted_revision IS NULL;
  IF src<>dest THEN UPDATE task_fixture.project_task q SET slot=s.pos FROM (SELECT id,(row_number() OVER(ORDER BY slot)-1)::int pos FROM task_fixture.project_task WHERE user_id=u AND project_id=src AND deleted_revision IS NULL) s WHERE q.user_id=u AND q.id=s.id;END IF;
 ELSIF op='delete' THEN
  UPDATE task_fixture.project_task SET project_id=NULL,slot=NULL,name=NULL,done=false,priority=NULL,deadline=NULL,workspace_revision=new_rev,deleted_revision=new_rev WHERE user_id=u AND id=tid;
  UPDATE task_fixture.project_task q SET slot=s.pos FROM (SELECT id,(row_number() OVER(ORDER BY slot)-1)::int pos FROM task_fixture.project_task WHERE user_id=u AND project_id=src AND deleted_revision IS NULL) s WHERE q.user_id=u AND q.id=s.id;
 ELSE UPDATE task_fixture.project_task SET done=done_value WHERE user_id=u AND id=tid;END IF;
 UPDATE task_fixture.project_task SET workspace_revision=new_rev WHERE user_id=u AND deleted_revision IS NULL;
 projected:=task_fixture.project_list_payload(u);
 UPDATE task_fixture.project_workspace SET revision=new_rev,mutation_id=p_mutation,payload=projected WHERE user_id=u;
 INSERT INTO task_fixture.project_receipt VALUES(u,p_mutation,dig,new_rev);
 RETURN jsonb_build_object('state','saved','revision',new_rev,'payload',projected);
END $f$;
REVOKE ALL ON FUNCTION task_fixture.project_list_payload(uuid),task_fixture.apply_project_task(uuid,bigint,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION task_fixture.project_list_payload(uuid),task_fixture.apply_project_task(uuid,bigint,uuid,jsonb) TO task_actor;
INSERT INTO task_fixture.project_workspace VALUES('10000000-0000-4000-8000-000000000001',1,'20000000-0000-4000-8000-000000000001','[]'),('10000000-0000-4000-8000-000000000002',1,'20000000-0000-4000-8000-000000000002','[]');
INSERT INTO task_fixture.project VALUES('10000000-0000-4000-8000-000000000001','same-project',0,'Same project','desc A','notes A','instructions A',false),('10000000-0000-4000-8000-000000000001','destination',1,'Destination','desc B','notes B','instructions B',true),('10000000-0000-4000-8000-000000000002','foreign-only',0,'Foreign','private fixture','private fixture','private fixture',false);
INSERT INTO task_fixture.project_task VALUES
('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','same-project',0,'same',false,3,'2027-01-01',1,NULL),
('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002','same-project',1,'same',true,1,NULL,1,NULL),
('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000003','destination',0,'existing',false,2,'2027-02-01',1,NULL),
('10000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000001','foreign-only',0,'FOREIGN_TASK',false,0,NULL,1,NULL);
UPDATE task_fixture.project_workspace w SET payload=task_fixture.project_list_payload(w.user_id);
SET ROLE task_actor;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';b uuid:='10000000-0000-4000-8000-000000000002';t1 uuid:='30000000-0000-4000-8000-000000000001';t2 uuid:='30000000-0000-4000-8000-000000000002';t3 uuid:='30000000-0000-4000-8000-000000000003';m1 uuid:='40000000-0000-4000-8000-000000000021';m2 uuid:='40000000-0000-4000-8000-000000000022';m3 uuid:='40000000-0000-4000-8000-000000000023';m4 uuid:='40000000-0000-4000-8000-000000000024';r jsonb;op jsonb;BEGIN
 op:=jsonb_build_object('action','move','id',t1,'projectId','destination','beforeId',t3);
 r:=task_fixture.apply_project_task(a,1,m1,op);
 IF r->>'revision'<>'2' OR r->'payload'->0->>'notes'<>'notes A' OR r->'payload'->1->>'instructions'<>'instructions B' OR r->'payload'->1->>'archived'<>'true' OR r->'payload'->1->'tasks'->0<>jsonb_build_object('name','same','done',false,'priority',3,'deadline','2027-01-01') OR r->'payload'->0->'tasks'->0->>'done'<>'true' OR r::text LIKE '%FOREIGN_TASK%' THEN RAISE EXCEPTION 'move loses metadata or source identity';END IF;
 IF task_fixture.apply_project_task(a,2,m2,jsonb_build_object('action','move','id',t1,'projectId','foreign-only','beforeId',NULL))->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign destination accepted';END IF;
 r:=task_fixture.apply_project_task(a,2,m2,jsonb_build_object('action','set_done','id',t1,'done',true));
 IF r->>'revision'<>'3' OR r->'payload'->1->'tasks'->0->>'done'<>'true' OR r->'payload'->1->'tasks'->0->>'priority'<>'3' THEN RAISE EXCEPTION 'moved identity or metadata lost';END IF;
 r:=task_fixture.apply_project_task(a,3,m3,jsonb_build_object('action','delete','id',t1));
 IF r->>'revision'<>'4' OR jsonb_array_length(r->'payload'->1->'tasks')<>1 OR r->'payload'->1->'tasks'->0->>'name'<>'existing' OR NOT EXISTS(SELECT 1 FROM task_fixture.project_task WHERE user_id=a AND id=t1 AND name IS NULL AND deadline IS NULL AND project_id IS NULL AND deleted_revision=4) THEN RAISE EXCEPTION 'delete not minimal';END IF;
 IF task_fixture.apply_project_task(a,1,m1,op)<>jsonb_build_object('state','replayed','appliedRevision',2,'currentRevision',4) OR task_fixture.apply_project_task(a,2,m4,jsonb_build_object('action','set_done','id',t2,'done',false))->>'state'<>'conflict' OR task_fixture.apply_project_task(a,4,m4,jsonb_build_object('action','move','id',t1,'projectId','same-project','beforeId',NULL))->>'state'<>'not_found' THEN RAISE EXCEPTION 'replay stale or resurrection'; END IF;
 BEGIN PERFORM task_fixture.apply_project_task(b,1,m4,jsonb_build_object('action','delete','id',t1));RAISE EXCEPTION 'cross account';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
UPDATE task_fixture.project_workspace SET revision=5 WHERE user_id='10000000-0000-4000-8000-000000000001';
SET ROLE task_actor;
DO $t$ BEGIN IF task_fixture.apply_project_task('10000000-0000-4000-8000-000000000001',5,'40000000-0000-4000-8000-000000000025','{"action":"set_done","id":"30000000-0000-4000-8000-000000000002","done":false}')->>'state'<>'reconciliation_required' THEN RAISE EXCEPTION 'old writer revision drift';END IF; END $t$;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
DO $t$ BEGIN IF task_fixture.project_list_payload('10000000-0000-4000-8000-000000000002')->0->'tasks'->0->>'name'<>'FOREIGN_TASK' THEN RAISE EXCEPTION 'foreign changed';END IF;RAISE NOTICE 'PROJECT_TASK_CAS_PASS exact move scope, metadata, stable identity, minimal tombstone, replay, stale v1.';END $t$;
RESET ROLE;
