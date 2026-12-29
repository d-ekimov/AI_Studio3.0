\set ON_ERROR_STOP on
\ir canonical-workspace-v2-test.sql
UPDATE ravdic_shared_route_private.control SET workspace_ready=true;
\ir canonical-workspace-import-v2-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa77';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa78';p text;h text;x jsonb;newp uuid;BEGIN
 p:='[{"id":"legacy-0","name":"Existing web project","description":"local copy","notes":"Local private note","instructions":"local instruction","archived":false,"tasks":[{"name":"Same title","done":false,"priority":3,"deadline":"2027-01-03"},{"name":"Same title","done":true,"priority":1,"deadline":null}]},{"id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01","name":"Existing web project","description":"Existing desc","notes":"Mobile notes","instructions":"Keep detailed","archived":true,"tasks":[]}]';
 h:=encode(sha256(convert_to(p,'UTF8')),'hex');
 x:=public.ai_shared_workspace_import_v2(a,7,m,s,'projects',p,h,false);IF x->>'state'<>'consent_required' THEN RAISE EXCEPTION 'import consent bypass %',x;END IF;
 x:=public.ai_shared_workspace_import_v2(a,7,m,s,'projects',p,repeat('0',64),true);IF x->>'state'<>'backup_mismatch' THEN RAISE EXCEPTION 'backup digest mismatch accepted %',x;END IF;
 x:=public.ai_shared_workspace_import_v2(a,6,m,s,'projects',p,h,true);IF x->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale import %',x;END IF;
 x:=public.ai_shared_workspace_import_v2(a,7,m,s,'projects',p,h,true);
 IF x->>'state'<>'saved' OR x->>'revision'<>'8' OR x->>'projectCount'<>'1' OR x->>'taskCount'<>'2' OR jsonb_array_length(x->'payload'->'projects')<>2 OR jsonb_array_length(x->'payload'->'tasks')<>3 THEN RAISE EXCEPTION 'nonempty cloud import failed %',x;END IF;
 SELECT (v->>'id')::uuid INTO STRICT newp FROM jsonb_array_elements(x->'payload'->'projects') v WHERE v->>'notes'='Local private note';
 IF (SELECT count(*) FROM jsonb_array_elements(x->'payload'->'tasks') v WHERE v->>'projectId'=newp::text AND v->>'title'='Same title')<>2 THEN RAISE EXCEPTION 'distinct same-name tasks collapsed';END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(x->'payload'->'projects') v WHERE v->>'id'='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01' AND v->>'icon'='✦' AND v->>'state'='Идея' AND v->>'color'='blue-bg') THEN RAISE EXCEPTION 'existing web metadata overwritten';END IF;
 PERFORM set_config('fixture.imported_project',newp::text,false),set_config('fixture.import_projects_payload',p,false),set_config('fixture.import_projects_hash',h,false);
 x:=public.ai_shared_workspace_import_v2(a,7,m,s,'projects',p,h,true);IF x->>'state'<>'replayed' OR x->>'revision'<>'8' THEN RAISE EXCEPTION 'lost import acknowledgement %',x;END IF;
 x:=public.ai_shared_workspace_import_v2(a,8,gen_random_uuid(),gen_random_uuid(),'projects',p,h,true);IF x->>'state'<>'possible_duplicate' THEN RAISE EXCEPTION 'different source same snapshot duplicated %',x;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM ravdic_shared_route_private.workspace_import_map WHERE user_id='11111111-1111-4111-8111-111111111111' AND kind='projects')<>4 OR (SELECT count(DISTINCT target_id) FROM ravdic_shared_route_private.workspace_import_map WHERE user_id='11111111-1111-4111-8111-111111111111' AND entity_kind='project_task')<>2 THEN RAISE EXCEPTION 'exact import identities missing';END IF;
END $f$;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa77';p text:='{"names":["Same title","Another task"],"done":[0]}';h text;x jsonb;bad text;BEGIN
 h:=encode(sha256(convert_to(p,'UTF8')),'hex');x:=public.ai_shared_workspace_import_v2(a,8,gen_random_uuid(),s,'tasks',p,h,true);
 IF x->>'state'<>'saved' OR x->>'revision'<>'9' OR x->>'taskCount'<>'2' OR jsonb_array_length(x->'payload'->'tasks')<>5 THEN RAISE EXCEPTION 'flat legacy tasks not added %',x;END IF;
 bad:='{"names":["Changed after first import","Another task"],"done":[0]}';x:=public.ai_shared_workspace_import_v2(a,9,gen_random_uuid(),s,'tasks',bad,encode(sha256(convert_to(bad,'UTF8')),'hex'),true);IF x->>'state'<>'source_conflict' THEN RAISE EXCEPTION 'changed snapshot silently added %',x;END IF;
 bad:='[{"id":"legacy-atomic","name":"Must roll back","description":"","notes":"","instructions":"","archived":false,"tasks":[]},{"id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01","name":"Different local","description":"","notes":"","instructions":"","archived":false,"tasks":[]}]';x:=public.ai_shared_workspace_import_v2(a,9,gen_random_uuid(),gen_random_uuid(),'projects',bad,encode(sha256(convert_to(bad,'UTF8')),'hex'),true);IF x->>'state'<>'identity_conflict' THEN RAISE EXCEPTION 'identity conflict not blocked %',x;END IF;
 bad:='[{"id":"cloud-bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01","name":"Other project","description":"Other","notes":"","instructions":"","archived":false,"tasks":[]}]';x:=public.ai_shared_workspace_import_v2(a,9,gen_random_uuid(),gen_random_uuid(),'projects',bad,encode(sha256(convert_to(bad,'UTF8')),'hex'),true);IF x->>'state'<>'identity_conflict' THEN RAISE EXCEPTION 'foreign cloud ID admitted %',x;END IF;
 bad:='[{"id":"legacy-baddate","name":"Invalid date","description":"","notes":"","instructions":"","archived":false,"tasks":[{"name":"Invalid","done":false,"priority":1,"deadline":"2027-02-31"}]}]';x:=public.ai_shared_workspace_import_v2(a,9,gen_random_uuid(),gen_random_uuid(),'projects',bad,encode(sha256(convert_to(bad,'UTF8')),'hex'),true);IF x->>'state'<>'invalid' THEN RAISE EXCEPTION 'invalid date admitted %',x;END IF;
 x:=public.ai_shared_workspace_read_v2(a);IF x->>'revision'<>'9' OR jsonb_array_length(x->'payload'->'projects')<>2 THEN RAISE EXCEPTION 'partial conflicting import committed';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,9,gen_random_uuid(),jsonb_build_object('action','project_delete','id',current_setting('fixture.imported_project')::uuid,'confirmed',true));IF x->>'state'<>'saved' OR x->>'revision'<>'10' THEN RAISE EXCEPTION 'later canonical delete failed';END IF;
 x:=public.ai_shared_workspace_import_v2(a,10,gen_random_uuid(),s,'projects',current_setting('fixture.import_projects_payload'),current_setting('fixture.import_projects_hash'),true);IF x->>'state'<>'replayed' OR x->>'revision'<>'10' OR jsonb_array_length(x->'payload'->'projects')<>1 THEN RAISE EXCEPTION 'deleted import resurrected %',x;END IF;
 BEGIN PERFORM public.ai_shared_workspace_import_v2('22222222-2222-4222-8222-222222222222',0,gen_random_uuid(),gen_random_uuid(),'tasks',p,h,true);RAISE EXCEPTION 'foreign import permitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM public.ai_projects WHERE name='Must roll back') OR (SELECT count(*) FROM ravdic_shared_route_private.workspace_import_batches WHERE user_id='11111111-1111-4111-8111-111111111111')<>2 OR (SELECT count(*) FROM ravdic_shared_route_private.workspace_import_map WHERE user_id='11111111-1111-4111-8111-111111111111')<>6 OR NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01' AND description='Other updated') THEN RAISE EXCEPTION 'import atomic or foreign invariant failed';END IF;
 RAISE NOTICE 'SHARED_WORKSPACE_IMPORT_V2_PASS consent and exact backup digest, nonempty cloud preserved, stable map, no title guessing, source replay and conflict, atomic failure, deletion no resurrection';
END $f$;
