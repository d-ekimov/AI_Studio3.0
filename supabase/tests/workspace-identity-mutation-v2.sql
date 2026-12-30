-- Native disposable socket fixture: phase-one + mutation extension exact RPC.
DO $guard$ BEGIN IF current_database()<>'sync_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'fixture only';END IF;END $guard$;
DO $t$ BEGIN IF (SELECT mode FROM ravdic_workspace_identity_private.mutation_control)<>'disabled' OR EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.mutation_pilot_accounts UNION ALL SELECT 1 FROM ravdic_workspace_identity_private.mutation_receipts UNION ALL SELECT 1 FROM ravdic_workspace_identity_private.tombstones) OR has_function_privilege('anon','public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb)','EXECUTE') OR has_table_privilege('authenticated','ravdic_workspace_identity_private.tombstones','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'Mutation default closed';END IF;END $t$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"11111111-1111-4111-8111-111111111119","aal":"aal1"}',false);
DO $t$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';BEGIN
 IF public.ai_mobile_workspace_write_v1(a,'tasks',0,'40000000-0000-4000-8000-000000000001','{"names":["Same","Same","Other"],"done":[1]}')->>'status'<>'saved' THEN RAISE EXCEPTION 'v1 fixture tasks';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'projects',0,'40000000-0000-4000-8000-000000000101','[{"id":"proj-1","name":"First","description":"Description","notes":"Note","instructions":"Instructions","archived":false,"tasks":[{"name":"Same","done":false,"priority":3,"deadline":"2027-01-03"},{"name":"Same","done":true,"priority":0,"deadline":null}]},{"id":"proj-2","name":"Second","description":"Second desc","notes":"Second notes","instructions":"Second instructions","archived":true,"tasks":[{"name":"Existing","done":false,"priority":1,"deadline":null}]}]')->>'status'<>'saved' THEN RAISE EXCEPTION 'v1 fixture projects';END IF;
 BEGIN PERFORM public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',1,'40000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002','{}'); RAISE EXCEPTION 'Disabled gate opened'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $t$;
RESET ROLE;
UPDATE ravdic_workspace_identity_private.control SET mode='pilot';
INSERT INTO ravdic_workspace_identity_private.pilot_accounts VALUES('11111111-1111-4111-8111-111111111111',true,clock_timestamp()+interval '1 hour');
SET ROLE authenticated;
DO $t$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';BEGIN
 IF public.ai_mobile_workspace_identity_enroll_v2(a,'tasks',1,'40000000-0000-4000-8000-000000000001')->>'status'<>'ready' OR public.ai_mobile_workspace_identity_enroll_v2(a,'projects',1,'40000000-0000-4000-8000-000000000101')->>'status'<>'ready' THEN RAISE EXCEPTION 'Phase-one enroll';END IF;
 BEGIN PERFORM public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',1,'40000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002','{}');RAISE EXCEPTION 'Mutation gate follows enrollment';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
UPDATE ravdic_workspace_identity_private.mutation_control SET mode='pilot';
INSERT INTO ravdic_workspace_identity_private.mutation_pilot_accounts VALUES('11111111-1111-4111-8111-111111111111',true,clock_timestamp()+interval '1 hour');
SET ROLE authenticated;
DO $t$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111'; m uuid[]:=ARRAY['40000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000003','40000000-0000-4000-8000-000000000004','40000000-0000-4000-8000-000000000005','40000000-0000-4000-8000-000000000006','40000000-0000-4000-8000-000000000007']::uuid[]; x uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaa204'; t0 uuid;t1 uuid;t2 uuid; r jsonb; p jsonb; op jsonb;
BEGIN
 r:=public.ai_mobile_workspace_identity_read_v2(a,'tasks');t0:=(r->'identities'->0->>'task_id')::uuid;t1:=(r->'identities'->1->>'task_id')::uuid;t2:=(r->'identities'->2->>'task_id')::uuid;
 op:=jsonb_build_object('action','create','id',x,'projectId',NULL,'beforeId',t1,'value',jsonb_build_object('name','New','done',false));
 r:=public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',1,m[1],m[2],op);
 IF r->>'revision'<>'2' OR r->>'status'<>'saved' OR r ? 'payload' OR public.ai_mobile_workspace_read_v1(a,'tasks')->'payload' <> '{"names":["Same","New","Same","Other"],"done":[2]}'::jsonb OR public.ai_mobile_workspace_identity_read_v2(a,'tasks')->'identities'->1->>'task_id'<>x::text THEN RAISE EXCEPTION 'Standalone create before duplicate task';END IF;
 r:=public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',2,m[2],m[3],jsonb_build_object('action','set_done','id',t0,'done',true));
 IF r->>'revision'<>'3' OR public.ai_mobile_workspace_read_v1(a,'tasks')->'payload'->'done'<>'[0,2]'::jsonb THEN RAISE EXCEPTION 'Standalone set_done';END IF;
 r:=public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',3,m[3],m[4],jsonb_build_object('action','edit','id',t0,'value',jsonb_build_object('name','Renamed','done',false)));
 IF r->>'revision'<>'4' OR public.ai_mobile_workspace_read_v1(a,'tasks')->'payload'<>'{"names":["Renamed","New","Same","Other"],"done":[2]}'::jsonb THEN RAISE EXCEPTION 'Standalone edit';END IF;
 r:=public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',4,m[4],m[5],jsonb_build_object('action','move','id',t1,'projectId',NULL,'beforeId',t0));
 IF r->>'revision'<>'5' OR public.ai_mobile_workspace_read_v1(a,'tasks')->'payload'<>'{"names":["Same","Renamed","New","Other"],"done":[0]}'::jsonb OR public.ai_mobile_workspace_identity_read_v2(a,'tasks')->'identities'->0->>'task_id'<>t1::text THEN RAISE EXCEPTION 'Standalone reorder';END IF;
 r:=public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',5,m[5],m[6],jsonb_build_object('action','delete','id',t1));
 IF r->>'revision'<>'6' OR public.ai_mobile_workspace_read_v1(a,'tasks')->'payload'<>'{"names":["Renamed","New","Other"],"done":[]}'::jsonb OR public.ai_mobile_workspace_identity_read_v2(a,'tasks')->'identities'->2->>'task_id'<>t2::text THEN RAISE EXCEPTION 'Standalone tombstone';END IF;
 IF public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',6,m[6],m[7],jsonb_build_object('action','create','id',t1,'projectId',NULL,'beforeId',NULL,'value',jsonb_build_object('name','Resurrect','done',false)))->>'status'<>'task_conflict'
 OR public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',6,m[6],m[7],jsonb_build_object('action','delete','id',t1))->>'status'<>'not_found'
 OR public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',1,m[1],m[2],op)->>'status'<>'replayed'
 OR public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',1,m[1],m[2],op)->>'applied_revision'<>'2'
 OR public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',1,m[1],m[2],jsonb_set(op,'{value,name}','"Changed"'))->>'status'<>'mutation_conflict'
 OR public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',5,m[5],m[7],jsonb_build_object('action','delete','id',t0))->>'status'<>'conflict'
 THEN RAISE EXCEPTION 'Standalone stale/replay/no reuse';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'tasks',6,m[7],'{"names":["Legacy changed"],"done":[]}')->>'status'<>'saved' THEN RAISE EXCEPTION 'Legacy drift fixture';END IF;
 IF public.ai_mobile_workspace_identity_mutate_v2(a,'tasks',6,m[6],'40000000-0000-4000-8000-000000000008',jsonb_build_object('action','delete','id',t0))->>'status'<>'legacy_conflict' OR public.ai_mobile_workspace_identity_read_v2(a,'tasks')->>'status'<>'legacy_conflict' THEN RAISE EXCEPTION 'Legacy overwrite not refused';END IF;
END $t$;
RESET ROLE;
-- B has a real, distinct project but no v2 eligibility. All data below synthetic.
UPDATE auth.sessions SET aal='aal2' WHERE id='22222222-2222-4222-8222-222222222229';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
DO $t$ DECLARE b uuid:='22222222-2222-4222-8222-222222222222';BEGIN
 IF public.ai_mobile_workspace_write_v1(b,'projects',0,'40000000-0000-4000-8000-000000000201','[{"id":"foreign-only","name":"Foreign","description":"","notes":"","instructions":"","archived":false,"tasks":[{"name":"FOREIGN_PRIVATE","done":false,"priority":0,"deadline":null}]},{"id":"foreign-dest","name":"Dest","description":"","notes":"","instructions":"","archived":false,"tasks":[]}]')->>'status'<>'saved' THEN RAISE EXCEPTION 'Foreign v1 fixture';END IF;
 BEGIN PERFORM public.ai_mobile_workspace_identity_mutate_v2(b,'projects',1,'40000000-0000-4000-8000-000000000201','40000000-0000-4000-8000-000000000202','{}');RAISE EXCEPTION 'Outsider mutated';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"11111111-1111-4111-8111-111111111119","aal":"aal1"}',false);
DO $t$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:='22222222-2222-4222-8222-222222222222'; m uuid[]:=ARRAY['40000000-0000-4000-8000-000000000101','40000000-0000-4000-8000-000000000102','40000000-0000-4000-8000-000000000103','40000000-0000-4000-8000-000000000104','40000000-0000-4000-8000-000000000105','40000000-0000-4000-8000-000000000106']::uuid[]; x uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaa205'; t0 uuid;t1 uuid;t2 uuid; r jsonb; orig jsonb; p jsonb; val jsonb;
BEGIN
 orig:=public.ai_mobile_workspace_read_v1(a,'projects')->'payload';r:=public.ai_mobile_workspace_identity_read_v2(a,'projects');
 t0:=(r->'identities'->0->>'task_id')::uuid;t1:=(r->'identities'->1->>'task_id')::uuid;t2:=(r->'identities'->2->>'task_id')::uuid;
 val:=jsonb_build_object('name','New project task','done',false,'priority',2,'deadline','2027-02-01');
 r:=public.ai_mobile_workspace_identity_mutate_v2(a,'projects',1,m[1],m[2],jsonb_build_object('action','create','id',x,'projectId','proj-2','beforeId',t2,'value',val));
 IF r->>'revision'<>'2' THEN RAISE EXCEPTION 'Project create';END IF;
 IF public.ai_mobile_workspace_identity_mutate_v2(a,'projects',2,m[2],m[3],jsonb_build_object('action','edit','id',x,'value',jsonb_set(val,'{deadline}','"2027-99-99"')))->>'status'<>'invalid'
 OR public.ai_mobile_workspace_identity_mutate_v2(a,'projects',2,m[2],m[3],jsonb_build_object('action','edit','id',x,'value',jsonb_set(val,'{priority}','7')))->>'status'<>'invalid'
 OR public.ai_mobile_workspace_identity_mutate_v2(a,'projects',2,m[2],m[3],jsonb_build_object('action','move','id',t0,'projectId','foreign-only','beforeId',NULL))->>'status'<>'not_found'
 OR public.ai_mobile_workspace_identity_mutate_v2(a,'projects',2,m[2],m[3],jsonb_build_object('action','move','id',t0,'projectId','proj-2','beforeId',t1))->>'status'<>'not_found' THEN RAISE EXCEPTION 'Project validation/cross-owner';END IF;
 val:=jsonb_build_object('name','Edited','done',true,'priority',3,'deadline','2027-02-02');
 r:=public.ai_mobile_workspace_identity_mutate_v2(a,'projects',2,m[2],m[3],jsonb_build_object('action','edit','id',x,'value',val));
 IF r->>'revision'<>'3' OR public.ai_mobile_workspace_read_v1(a,'projects')->'payload'->1->'tasks'->0<>val THEN RAISE EXCEPTION 'Project priority/deadline edit';END IF;
 r:=public.ai_mobile_workspace_identity_mutate_v2(a,'projects',3,m[3],m[4],jsonb_build_object('action','move','id',t0,'projectId','proj-2','beforeId',t2));
 p:=public.ai_mobile_workspace_read_v1(a,'projects')->'payload';
 IF r->>'revision'<>'4' OR p->0->'tasks'->0<>orig->0->'tasks'->1 OR p->1->'tasks'->1<>orig->0->'tasks'->0 OR p->1->'tasks'->0<>val OR (p->0)-'tasks'<>(orig->0)-'tasks' OR (p->1)-'tasks'<>(orig->1)-'tasks' OR public.ai_mobile_workspace_identity_read_v2(a,'projects')->'identities'->2->>'task_id'<>t0::text THEN RAISE EXCEPTION 'Project move identity/content preservation';END IF;
 r:=public.ai_mobile_workspace_identity_mutate_v2(a,'projects',4,m[4],m[5],jsonb_build_object('action','delete','id',t0));
 p:=public.ai_mobile_workspace_read_v1(a,'projects')->'payload';
 IF r->>'revision'<>'5' OR p->1->'tasks'<>jsonb_build_array(val,orig->1->'tasks'->0) OR p->0->'tasks'<>jsonb_build_array(orig->0->'tasks'->1) OR (p->0)-'tasks'<>(orig->0)-'tasks' OR (p->1)-'tasks'<>(orig->1)-'tasks' OR p::text LIKE '%FOREIGN_PRIVATE%' THEN RAISE EXCEPTION 'Project deletion/source preservation';END IF;
 BEGIN PERFORM public.ai_mobile_workspace_identity_mutate_v2(b,'projects',1,m[1],m[2],'{}');RAISE EXCEPTION 'Foreign expected account';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM count(*) FROM ravdic_workspace_identity_private.mutation_receipts;RAISE EXCEPTION 'Direct receipt access';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
DO $t$ BEGIN IF (SELECT count(*) FROM ravdic_workspace_identity_private.mutation_receipts)<>9 OR (SELECT count(*) FROM ravdic_workspace_identity_private.tombstones)<>2 OR (SELECT count(*) FROM ravdic_workspace_identity_private.identities)<>6 OR EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.identities i JOIN ravdic_workspace_identity_private.tombstones t ON t.user_id=i.user_id AND t.kind=i.kind AND t.stable_id=i.stable_id) OR (SELECT revision FROM ravdic_workspace_identity_private.heads WHERE kind='tasks')<>6 OR (SELECT revision FROM public.ai_mobile_workspace_records WHERE user_id='11111111-1111-4111-8111-111111111111' AND kind='tasks')<>7 THEN RAISE EXCEPTION 'Receipt/tombstone atomicity';END IF;END $t$;
UPDATE ravdic_workspace_identity_private.mutation_pilot_accounts SET allowed_until=clock_timestamp()-interval '1 second';
SET ROLE authenticated;
DO $t$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';BEGIN
 IF public.ai_mobile_workspace_identity_read_v2(a,'projects')->>'status'<>'ready' THEN RAISE EXCEPTION 'Independent read pilot disturbed';END IF;
 BEGIN PERFORM public.ai_mobile_workspace_identity_mutate_v2(a,'projects',5,'40000000-0000-4000-8000-000000000105','40000000-0000-4000-8000-000000000106','{}');RAISE EXCEPTION 'Expired mutation gate opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
UPDATE ravdic_workspace_identity_private.mutation_pilot_accounts SET allowed_until=clock_timestamp()+interval '1 hour';
UPDATE auth.sessions SET not_after=clock_timestamp()-interval '1 second' WHERE id='11111111-1111-4111-8111-111111111119';
SET ROLE authenticated;
DO $t$ BEGIN BEGIN PERFORM public.ai_mobile_workspace_identity_mutate_v2('11111111-1111-4111-8111-111111111111','projects',5,'40000000-0000-4000-8000-000000000105','40000000-0000-4000-8000-000000000106','{}');RAISE EXCEPTION 'Revoked session opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $t$;
RESET ROLE;
UPDATE auth.sessions SET not_after=NULL WHERE id='11111111-1111-4111-8111-111111111119';
SELECT 'WORKSPACE_V2_ACTUAL_CANONICAL_MUTATIONS_PASS' AS result;
