\set ON_ERROR_STOP on
\ir canonical-project-context-v3-test.sql
\ir project-memory-v1-candidate.sql
\ir project-selected-context-core.sql
\ir project-selected-ordinary.sql
UPDATE ravdic_shared_route_private.control SET project_memory_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf40';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf41';r jsonb;BEGIN
 r:=public.ai_shared_project_selection_capability_v4(a);IF r->>'enabled'<>'false' THEN RAISE EXCEPTION 'default enabled';END IF;
 BEGIN PERFORM public.ai_shared_project_turn_prepare_v4(a,c,gen_random_uuid(),gen_random_uuid(),1,'chatgpt','typed',p,2,'{"fields":["description"],"taskIds":[],"memoryIds":[]}',true);RAISE EXCEPTION 'disabled selected route';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_workspace_apply_v2(a,2,gen_random_uuid(),jsonb_build_object('action','project_create','id',p,'patch',jsonb_build_object('name','Large project','description','SELECTED_DESCRIPTION','notes',repeat('N',8000),'instructions',repeat('I',8000))));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'project create %',r;END IF;
 r:=public.ai_shared_workspace_apply_v2(a,3,gen_random_uuid(),jsonb_build_object('action','task_create','id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf42','patch',jsonb_build_object('title','SELECTED_TASK','projectId',p)));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'task create';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,4,gen_random_uuid(),jsonb_build_object('action','task_create','id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf43','patch',jsonb_build_object('title','UNSELECTED_TASK','projectId',p)));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'task create';END IF;
 r:=public.ai_shared_project_memory_apply_v1(a,p,5,gen_random_uuid(),jsonb_build_object('action','create','id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf44','patch',jsonb_build_object('title','Memory','content','SELECTED_PRIVATE_MEMORY','pinned',true)));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'memory create %',r;END IF;
 r:=public.ai_shared_project_memory_apply_v1(a,p,6,gen_random_uuid(),jsonb_build_object('action','create','id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf45','patch',jsonb_build_object('title','Other','content','UNSELECTED_PRIVATE_MEMORY')));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'memory create';END IF;
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','selected fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'chat create';END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,gen_random_uuid(),gen_random_uuid(),1,'chatgpt','typed',p,7,true);IF r->>'state'<>'capacity' THEN RAISE EXCEPTION 'large project bypassed bound %',r;END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET canonical_project_selection_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf40';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf41';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf46';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf47';sel jsonb:='{"fields":["description"],"taskIds":["aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf42"],"memoryIds":["aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf44"]}';r jsonb;s jsonb;BEGIN
 r:=public.ai_shared_project_turn_prepare_v4(a,c,rq,m,1,'chatgpt','typed',p,7,sel,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent bypass';END IF;
 r:=public.ai_shared_project_turn_prepare_v4(a,c,rq,m,1,'chatgpt','typed',p,7,sel||jsonb_build_object('memoryIds',jsonb_build_array('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1')),true);IF r->>'state'<>'reference_conflict' THEN RAISE EXCEPTION 'foreign/missing memory admitted %',r;END IF;
 r:=public.ai_shared_project_turn_prepare_v4(a,c,rq,m,1,'chatgpt','typed',p,7,sel||jsonb_build_object('fields',jsonb_build_array('description','description')),true);IF r->>'state'<>'invalid' THEN RAISE EXCEPTION 'duplicate selection admitted';END IF;
 r:=public.ai_shared_project_turn_prepare_v4(a,c,rq,m,1,'chatgpt','typed',p,7,sel||jsonb_build_object('fields',jsonb_build_array('notes','instructions')),true);IF r->>'state'<>'capacity' THEN RAISE EXCEPTION 'oversize selection truncated';END IF;
 r:=public.ai_shared_project_turn_prepare_v4(a,c,rq,m,1,'chatgpt','typed',p,7,sel,true);IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'selected context %',r;END IF;
 r:=public.ai_shared_project_context_read_v3(a,c,ARRAY[m]);s:=r->'cards'->0->'snapshot';IF s->>'version'<>'4' OR s->'selection'<>sel OR s->'project'->>'description'<>'SELECTED_DESCRIPTION' OR s->'project'?'notes' OR s->'project'?'instructions' OR jsonb_array_length(s->'tasks')<>1 OR s->'tasks'->0->>'title'<>'SELECTED_TASK' OR jsonb_array_length(s->'memories')<>1 OR s->'memories'->0->>'content'<>'SELECTED_PRIVATE_MEMORY' THEN RAISE EXCEPTION 'selected card %',s;END IF;
 r:=public.ai_shared_project_memory_apply_v1(a,p,7,gen_random_uuid(),jsonb_build_object('action','patch','id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf44','patch',jsonb_build_object('content','EDITED_PRIVATE_MEMORY')));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'memory edit %',r;END IF;
 r:=public.ai_shared_project_turn_prepare_v4(a,c,rq,m,1,'chatgpt','typed',p,7,sel,true);IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'exact late replay %',r;END IF;
 r:=public.ai_shared_project_turn_prepare_v4(a,c,rq,m,1,'chatgpt','typed',p,7,sel||jsonb_build_object('memoryIds','[]'::jsonb),true);IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed receipt accepted';END IF;
 r:=public.ai_shared_project_context_read_v3(a,c,ARRAY[m]);IF r->'cards'->0->'snapshot'->'memories'->0->>'content'<>'SELECTED_PRIVATE_MEMORY' THEN RAISE EXCEPTION 'old frozen memory changed';END IF;
END $f$;
RESET ROLE;
-- Complete earlier synthetic running job, then new selected memory research.
SET ROLE service_role;
DO $f$ DECLARE j public.research_jobs;BEGIN SELECT * INTO STRICT j FROM public.research_jobs WHERE request_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf07';
 PERFORM public.research_finish_step(j.id,public.research_begin_call(j.id,'search:0',1),'{}','ready','fixture previous ready','[{"label":"S1","url":"https://previous-selection.fixture.invalid","title":"fixture","content":"synthetic source","published_at":null,"fetched_at":"2026-12-29T12:00:00Z"}]',NULL,1);END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf40';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf48';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf49';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf50';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','selected research','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture chat';END IF;
 r:=public.ai_shared_project_turn_prepare_v4(a,c,rq,m,1,'chatgpt','typed only selection search',p,8,'{"fields":[],"taskIds":[],"memoryIds":["aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf44"]}',true,'web');IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'selected memory research %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf48';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf49';r jsonb;j public.research_jobs;BEGIN
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);IF r->>'state'<>'queued' THEN RAISE EXCEPTION 'selected search %',r;END IF;j:=public.research_claim((r->>'researchId')::uuid);IF j.query<>'typed only selection search' THEN RAISE EXCEPTION 'selected private memory leaked to search';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN RAISE NOTICE 'SELECTED_PROJECT_ORDINARY_PASS large project explicit fields/tasks/memory, no truncation, immutable snapshot, typed search only';END $f$;
