\set ON_ERROR_STOP on
\ir canonical-workspace-v2-test.sql
\ir project-memory-v1-candidate.sql
UPDATE ravdic_shared_route_private.control SET workspace_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01';x jsonb;BEGIN
 x:=public.ai_shared_project_memory_capability_v1(a);IF x->>'enabled'<>'false' THEN RAISE EXCEPTION 'default enabled';END IF;
 BEGIN PERFORM public.ai_shared_project_memory_read_v1(a,p);RAISE EXCEPTION 'default memory access';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM count(*) FROM ravdic_shared_route_private.project_memory;RAISE EXCEPTION 'direct memory rows exposed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET project_memory_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01';e uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaae1';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaae2';x jsonb;op jsonb;BEGIN
 op:=jsonb_build_object('action','create','id',e,'patch',jsonb_build_object('title','Manual memory','content','PRIVATE_MEMORY_MARKER','pinned',true));
 x:=public.ai_shared_project_memory_read_v1(a,p);IF x->>'revision'<>'7' OR x->'memories'<>'[]'::jsonb THEN RAISE EXCEPTION 'initial view';END IF;
 x:=public.ai_shared_project_memory_apply_v1(a,p,7,m,op);IF x->>'state'<>'saved' OR x->>'revision'<>'8' OR x->'memories'->0->>'id'<>e::text THEN RAISE EXCEPTION 'create %',x;END IF;
 x:=public.ai_shared_project_memory_apply_v1(a,p,7,m,op);IF x->>'state'<>'replayed' THEN RAISE EXCEPTION 'exact replay %',x;END IF;
 x:=public.ai_shared_workspace_apply_v2(a,7,gen_random_uuid(),jsonb_build_object('action','project_patch','id',p,'patch',jsonb_build_object('name','stale project edit')));IF x->>'state'<>'conflict' THEN RAISE EXCEPTION 'memory edit did not invalidate workspace revision';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,8,m,jsonb_build_object('action','project_patch','id',p,'patch',jsonb_build_object('name','receipt collision')));IF x->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'cross operation mutation collision';END IF;
 x:=public.ai_shared_project_memory_apply_v1(a,p,7,gen_random_uuid(),jsonb_build_object('action','patch','id',e,'patch',jsonb_build_object('content','stale')));IF x->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale memory edit admitted';END IF;
 x:=public.ai_shared_project_memory_apply_v1(a,p,8,gen_random_uuid(),jsonb_build_object('action','patch','id',e,'patch',jsonb_build_object('content','UPDATED_PRIVATE_MEMORY')));IF x->>'state'<>'saved' THEN RAISE EXCEPTION 'patch %',x;END IF;
 x:=public.ai_shared_project_memory_receipt_v1(a,p,m);IF x->>'appliedRevision'<>'8' OR x->>'revision'<>'9' OR x->'memories'->0->>'content'<>'UPDATED_PRIVATE_MEMORY' THEN RAISE EXCEPTION 'lost receipt current view %',x;END IF;
 x:=public.ai_shared_project_memory_read_v1(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01');IF x->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign project read';END IF;
 BEGIN PERFORM public.ai_shared_project_memory_read_v1('22222222-2222-4222-8222-222222222222',p);RAISE EXCEPTION 'foreign account read';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.ai_shared_project_memory_apply_v1(a,p,9,gen_random_uuid(),jsonb_build_object('action','delete','id',e));IF x->>'state'<>'consent_required' THEN RAISE EXCEPTION 'delete consent bypass';END IF;
 x:=public.ai_shared_project_memory_apply_v1(a,p,9,gen_random_uuid(),jsonb_build_object('action','delete','id',e,'confirmed',true));IF x->>'state'<>'saved' OR x->'memories'<>'[]'::jsonb THEN RAISE EXCEPTION 'physical deletion %',x;END IF;
 x:=public.ai_shared_project_memory_apply_v1(a,p,10,gen_random_uuid(),op);IF x->>'state'<>'gone' THEN RAISE EXCEPTION 'resurrection admitted';END IF;
 x:=public.ai_shared_project_memory_apply_v1(a,p,10,gen_random_uuid(),jsonb_build_object('action','create','id',gen_random_uuid(),'patch',jsonb_build_object('title','Second memory','content','SECOND_PRIVATE_MEMORY')));IF x->>'state'<>'saved' THEN RAISE EXCEPTION 'second memory %',x;END IF;
 x:=public.ai_shared_workspace_apply_v2(a,11,gen_random_uuid(),jsonb_build_object('action','project_delete','id',p,'confirmed',true));IF x->>'state'<>'saved' THEN RAISE EXCEPTION 'project deletion %',x;END IF;
 x:=public.ai_shared_project_memory_read_v1(a,p);IF x->>'state'<>'not_found' THEN RAISE EXCEPTION 'project memory orphan read';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_memory) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_memory_tombstones WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaae1') THEN RAISE EXCEPTION 'memory physical deletion failed';END IF;
 RAISE NOTICE 'PROJECT_MEMORY_CAS_PASS private explicit memory, cross-device shared revision, exact receipt, stale and foreign denied, consent, physical delete and project cascade';
END $f$;
