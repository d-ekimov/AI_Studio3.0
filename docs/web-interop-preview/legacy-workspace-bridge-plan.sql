-- Disposable native PostgreSQL rehearsal only. Never deploy this fixture.
DO $g$ BEGIN IF current_database()<>'ravdic_workspace_bridge_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable local fixture required'; END IF; END $g$;
CREATE SCHEMA workspace_fixture;
CREATE TABLE workspace_fixture.ai_projects(id uuid PRIMARY KEY,user_id uuid NOT NULL,description text,state text,icon text,color text);
CREATE TABLE workspace_fixture.ai_tasks(id uuid PRIMARY KEY,user_id uuid NOT NULL,project_id uuid,description text,tag text);
CREATE TABLE workspace_fixture.ai_sync_import_map(user_id uuid NOT NULL,source_namespace uuid NOT NULL,entity_kind text NOT NULL,local_id text NOT NULL,target_id uuid NOT NULL,PRIMARY KEY(user_id,source_namespace,entity_kind,local_id));
CREATE TABLE workspace_fixture.mobile_workspace(user_id uuid NOT NULL,kind text NOT NULL,revision bigint NOT NULL,payload jsonb NOT NULL,PRIMARY KEY(user_id,kind));
-- Proposed sidecar contract, not the currently deployed schema. Stable UUID survives index changes;
-- the slot projection must be reconciled at the exact workspace revision before any write.
CREATE TABLE workspace_fixture.task_identity_sidecar(
 user_id uuid NOT NULL,kind text NOT NULL,project_local_id text NOT NULL,slot int NOT NULL CHECK(slot>=0),workspace_revision bigint NOT NULL,
 stable_task_id uuid NOT NULL,legacy_task_id uuid,deleted boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,stable_task_id),UNIQUE(user_id,kind,project_local_id,slot,workspace_revision),
 CHECK(kind IN('tasks','projects')),CHECK((kind='tasks' AND project_local_id='') OR (kind='projects' AND project_local_id<>''))
);
CREATE FUNCTION workspace_fixture.plan(p_owner uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$
WITH legacy_projects AS(
 SELECT p.id,p.description,p.state,p.icon,p.color FROM workspace_fixture.ai_projects p WHERE p.user_id=p_owner
), mobile_projects AS(
 SELECT item->>'id' AS id,w.revision,jsonb_array_length(item->'tasks') AS slots
 FROM workspace_fixture.mobile_workspace w CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN w.kind='projects' AND jsonb_typeof(w.payload)='array' THEN w.payload ELSE '[]'::jsonb END) item
 WHERE w.user_id=p_owner AND w.kind='projects'
), links AS(
 SELECT DISTINCT p.id AS legacy_id,m.id AS mobile_id,m.revision FROM legacy_projects p JOIN mobile_projects m ON
 m.id=p.id::text OR m.id='cloud-'||p.id::text OR EXISTS(SELECT 1 FROM workspace_fixture.ai_sync_import_map x WHERE x.user_id=p_owner AND x.entity_kind='project' AND x.local_id=m.id AND x.target_id=p.id)
), reused AS(SELECT mobile_id FROM links GROUP BY mobile_id HAVING count(DISTINCT legacy_id)>1),
 project_plan AS(
 SELECT p.id,CASE WHEN count(l.mobile_id)>1 OR coalesce(bool_or(l.mobile_id IN(SELECT mobile_id FROM reused)),false) THEN 'ambiguous' WHEN count(l.mobile_id)=0 THEN 'unmapped' ELSE 'linked' END AS state,
 coalesce(jsonb_agg(jsonb_build_object('id',l.mobile_id,'revision',l.revision) ORDER BY l.mobile_id) FILTER(WHERE l.mobile_id IS NOT NULL),'[]'::jsonb) AS matches,
 (nullif(p.state,'') IS NOT NULL OR nullif(p.icon,'') IS NOT NULL OR nullif(p.color,'') IS NOT NULL) AS extended_metadata
 FROM legacy_projects p LEFT JOIN links l ON l.legacy_id=p.id GROUP BY p.id,p.state,p.icon,p.color
), slots AS(
 SELECT 'projects'::text AS kind,p.id AS project_local_id,p.revision,p.slots FROM mobile_projects p
 UNION ALL SELECT 'tasks','',w.revision,jsonb_array_length(w.payload->'names') FROM workspace_fixture.mobile_workspace w WHERE w.user_id=p_owner AND w.kind='tasks'
), legacy_tasks AS(
 SELECT t.id,t.project_id,t.description,t.tag FROM workspace_fixture.ai_tasks t WHERE t.user_id=p_owner
), task_links AS(
 SELECT t.id AS legacy_task_id,i.stable_task_id,i.kind,i.project_local_id,i.slot,i.workspace_revision,i.deleted,
 -- exact existing project link required; same title/index is never evidence.
 (i.kind='tasks' AND t.project_id IS NULL OR i.kind='projects' AND EXISTS(SELECT 1 FROM links l JOIN project_plan p ON p.id=l.legacy_id WHERE l.legacy_id=t.project_id AND l.mobile_id=i.project_local_id AND p.state='linked')) AS owner_scope,
 EXISTS(SELECT 1 FROM slots s WHERE s.kind=i.kind AND s.project_local_id=i.project_local_id AND s.revision=i.workspace_revision AND i.slot<s.slots) AS current_slot
 FROM legacy_tasks t JOIN workspace_fixture.task_identity_sidecar i ON i.user_id=p_owner AND i.legacy_task_id=t.id
), task_plan AS(
 SELECT t.id,CASE WHEN t.project_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM legacy_projects p WHERE p.id=t.project_id) THEN 'foreign_or_missing_project'
 WHEN count(l.stable_task_id)=0 THEN 'requires_stable_identity'
 WHEN count(l.stable_task_id)>1 THEN 'ambiguous'
 WHEN bool_or(l.deleted) THEN 'blocked_tombstone'
 WHEN NOT bool_and(l.owner_scope AND l.current_slot) THEN 'stale_or_invalid_slot'
 ELSE 'linked' END AS state,
 (nullif(t.description,'') IS NOT NULL OR nullif(t.tag,'') IS NOT NULL) AS extended_metadata
 FROM legacy_tasks t LEFT JOIN task_links l ON l.legacy_task_id=t.id GROUP BY t.id,t.project_id,t.description,t.tag
)
SELECT jsonb_build_object('projects',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY id) FROM project_plan p),'[]'::jsonb),
'tasks',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY id) FROM task_plan t),'[]'::jsonb),'writesAuthorized',false)
$f$;
REVOKE ALL ON FUNCTION workspace_fixture.plan(uuid) FROM PUBLIC;
REVOKE ALL ON SCHEMA workspace_fixture FROM PUBLIC;
DO $t$
DECLARE a uuid:='10000000-0000-4000-8000-000000000001';b uuid:='10000000-0000-4000-8000-000000000002';
 p1 uuid:='20000000-0000-4000-8000-000000000001';p2 uuid:='20000000-0000-4000-8000-000000000002';pb uuid:='20000000-0000-4000-8000-000000000003';
 t1 uuid:='30000000-0000-4000-8000-000000000001';t2 uuid:='30000000-0000-4000-8000-000000000002';t3 uuid:='30000000-0000-4000-8000-000000000003';t4 uuid:='30000000-0000-4000-8000-000000000004';t5 uuid:='30000000-0000-4000-8000-000000000005';t6 uuid:='30000000-0000-4000-8000-000000000006';tb uuid:='30000000-0000-4000-8000-000000000007';
 ns uuid:='40000000-0000-4000-8000-000000000001';out jsonb;
BEGIN
 INSERT INTO workspace_fixture.ai_projects VALUES(p1,a,'desc','active','icon','purple'),(p2,a,'','','',''),(pb,b,'','','','');
 INSERT INTO workspace_fixture.ai_tasks VALUES(t1,a,p1,'desc','tag'),(t2,a,NULL,'',''),(t3,a,NULL,'',''),(t4,a,p1,'',''),(t5,a,pb,'',''),(t6,a,NULL,'',''),(tb,b,pb,'','');
 INSERT INTO workspace_fixture.mobile_workspace VALUES(a,'projects',7,jsonb_build_array(jsonb_build_object('id',p1::text,'tasks',jsonb_build_array('same','same')),jsonb_build_object('id','mapped-p2','tasks','[]'::jsonb))),
 (a,'tasks',5,'{"names":["same","same","same"],"done":[1]}'::jsonb),(b,'projects',3,jsonb_build_array(jsonb_build_object('id',pb::text,'tasks','[]'::jsonb)));
 INSERT INTO workspace_fixture.ai_sync_import_map VALUES(a,ns,'project','mapped-p2',p2);
 INSERT INTO workspace_fixture.task_identity_sidecar VALUES
 (a,'projects',p1::text,1,7,'50000000-0000-4000-8000-000000000001',t1,false),
 (a,'tasks','',0,4,'50000000-0000-4000-8000-000000000002',t2,false),
 (a,'tasks','',2,5,'50000000-0000-4000-8000-000000000003',t3,true),
 (a,'projects','mapped-p2',0,7,'50000000-0000-4000-8000-000000000004',t4,false),
 (a,'tasks','',1,5,'50000000-0000-4000-8000-000000000005',t5,false),
 (b,'tasks','',0,5,'50000000-0000-4000-8000-000000000006',t6,false);
 out:=workspace_fixture.plan(a);
 IF jsonb_array_length(out->'projects')<>2 OR jsonb_array_length(out->'tasks')<>6 OR (out->>'writesAuthorized')::boolean THEN RAISE EXCEPTION 'Owner scope';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(out->'projects') x WHERE x->>'state'<>'linked') THEN RAISE EXCEPTION 'Exact project link';END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(out->'projects') x WHERE x->>'id'=p1::text AND (x->>'extended_metadata')::boolean) THEN RAISE EXCEPTION 'Legacy metadata flag';END IF;
 FOR i IN 1..6 LOOP
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(out->'tasks') x WHERE x->>'id'=('30000000-0000-4000-8000-00000000000'||i::text) AND x->>'state'=(ARRAY['linked','stale_or_invalid_slot','blocked_tombstone','stale_or_invalid_slot','foreign_or_missing_project','requires_stable_identity'])[i]) THEN RAISE EXCEPTION 'Unexpected task classification %',i;END IF;
 END LOOP;
 IF jsonb_array_length(workspace_fixture.plan(b)->'tasks')<>1 THEN RAISE EXCEPTION 'Foreign tasks';END IF;
 RAISE NOTICE 'WORKSPACE_BRIDGE_METADATA_PASS exact projects stable task IDs stale slots tombstones foreign project metadata distinct names no writes';
END $t$;
