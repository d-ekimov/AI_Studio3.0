\set ON_ERROR_STOP on
\ir shared-cleanup-cancellation-test.sql
\ir shared-turn-for-chat-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae02';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','resume fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture';END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,rq,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae03',1,'chatgpt','resume text','short');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'prepare';END IF;
 r:=public.ai_shared_turn_for_chat_v2(a,c);IF r->>'state'<>'prepared' OR r->>'request'<>rq::text OR r->>'revision'<>'2' OR r?'content' OR r?'messages' THEN RAISE EXCEPTION 'exact resumed turn unavailable: %',r;END IF;
 r:=public.ai_shared_turn_for_chat_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');IF r->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign turn exposed';END IF;
 RAISE NOTICE 'SHARED_TURN_FOR_CHAT_PASS another device finds exact unresolved request without content or foreign data';
END $f$;
RESET ROLE;
