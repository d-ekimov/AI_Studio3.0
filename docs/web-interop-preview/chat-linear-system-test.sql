\set ON_ERROR_STOP on
\ir chat-branch-memory-test.sql
\ir chat-linear-system-fixture.sql
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='11111111-1111-4111-8111-111111112001';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','Linear system test','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'create %',r;END IF;
 r:=public.ai_chat_profile_change_v3(a,c,gen_random_uuid(),1,'instructions',true,NULL,'Fixture linear user system');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'instructions %',r;END IF;
 r:=public.ai_chat_profile_read_v3(a,ARRAY[c]);IF r->'rows'->0->>'instructionsDispatchReady'<>'false' THEN RAISE EXCEPTION 'default system enabled';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET linear_system_prompt_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='11111111-1111-4111-8111-111111112001';r jsonb;BEGIN
 r:=public.ai_chat_profile_read_v3(a,ARRAY[c]);IF r->'rows'->0->>'instructionsDispatchReady'<>'true' THEN RAISE EXCEPTION 'ready mismatch';END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,'11111111-1111-4111-8111-111111112002','11111111-1111-4111-8111-111111112003',2,'chatgpt','Linear prompt','medium');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'prepare %',r;END IF;
 r:=public.ai_chat_profile_change_v3(a,c,gen_random_uuid(),3,'instructions',true,NULL,'stale midturn');IF r->>'state'<>'turn_pending' THEN RAISE EXCEPTION 'midturn instruction changed';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='11111111-1111-4111-8111-111111112001';rq uuid:='11111111-1111-4111-8111-111111112002';r jsonb;BEGIN
 r:=public.ai_shared_turn_claim_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',c,rq);
 IF r->>'state'<>'admitted' OR jsonb_array_length(r->'messages')<>2 OR r->'messages'->0->>'role'<>'system' OR r->'messages'->0->>'content'<>'Fixture linear user system' OR r->'messages'->1->>'role'<>'user' OR r->'messages'->1->>'content'<>'Linear prompt' THEN RAISE EXCEPTION 'system claim %',r;END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,(r->>'claim')::uuid,'not_dispatched');IF r->>'state'<>'cancelled' THEN RAISE EXCEPTION 'settle %',r;END IF;
END $f$;
RESET ROLE;
SELECT 'CHAT_LINEAR_SYSTEM_PASS' result;
