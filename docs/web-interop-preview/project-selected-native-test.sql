\set ON_ERROR_STOP on
\ir native-canonical-project-v4-test.sql
\ir project-memory-v1-candidate.sql
\ir project-selected-context-core.sql
\ir project-selected-native.sql
UPDATE ravdic_shared_route_private.control SET project_memory_ready=true,canonical_project_selection_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad31';r jsonb;BEGIN
 r:=public.ai_shared_workspace_apply_v2(a,2,gen_random_uuid(),jsonb_build_object('action','project_create','id',p,'patch',jsonb_build_object('name','Selected native project','notes',repeat('n',8000),'instructions',repeat('i',8000),'description','ONLY_NATIVE_DESCRIPTION')));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture project %',r;END IF;
 r:=public.ai_shared_project_memory_apply_v1(a,p,3,gen_random_uuid(),jsonb_build_object('action','create','id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad32','patch',jsonb_build_object('title','Memory','content','SELECTED_NATIVE_MEMORY')));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture memory';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad31';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad33';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad34';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad35';plan jsonb:=current_setting('fixture.native_research_plan')::jsonb||jsonb_build_object('prompt','typed multi selected');sel jsonb:='{"fields":["description"],"taskIds":[],"memoryIds":["aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad32"]}';x jsonb;BEGIN
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,4,plan,NULL,NULL,true);IF x->>'state'<>'capacity' THEN RAISE EXCEPTION 'large native snapshot bypassed bound';END IF;
 x:=public.multi_041_create_project_v5(a,s,'aal2',c,b,r,p,4,sel,plan,NULL,NULL,false);IF x->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent bypass';END IF;
 x:=public.multi_041_create_project_v5(a,s,'aal2',c,b,r,p,4,sel,plan,NULL,NULL,true);IF x->>'state'<>'created' THEN RAISE EXCEPTION 'selected native %',x;END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_041_restore_project_v4(a,s,'aal2',c,b,NULL,20) WHERE content='typed multi selected' AND project_context->>'version'='4' AND project_context->'selection'=sel AND project_context->'memories'->0->>'content'='SELECTED_NATIVE_MEMORY' AND NOT (project_context->'project'?'notes') AND NOT(project_context->'project'?'instructions')) THEN RAISE EXCEPTION 'selected native card missing';END IF;
 x:=public.multi_041_create_project_v5(a,s,'aal2',c,b,r,p,4,sel,plan,NULL,NULL,true);IF x->>'state'<>'replayed' THEN RAISE EXCEPTION 'native selection replay';END IF;
 x:=public.multi_041_create_project_v5(a,s,'aal2',c,b,r,p,4,sel||jsonb_build_object('memoryIds','[]'::jsonb),plan,NULL,NULL,true);IF x->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed selection replay';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN RAISE NOTICE 'SELECTED_PROJECT_NATIVE_PASS exact selected project and memory, raw snapshot forbidden, no silent truncation, v4 history';END $f$;
