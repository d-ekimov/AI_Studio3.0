\set ON_ERROR_STOP on
\ir shared-real-text-turn-test.sql
SELECT set_config('fixture.other_chat',(SELECT id::text FROM public.ai_chats WHERE user_id='11111111-1111-4111-8111-111111111111' AND title LIKE 'synthetic page %' ORDER BY id LIMIT 1),false);
UPDATE auth.sessions SET not_after=now()+interval '1 hour';
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:=current_setting('fixture.other_chat')::uuid;rq uuid:=gen_random_uuid();m uuid:=gen_random_uuid();r jsonb;BEGIN
 r:=public.ai_shared_turn_prepare_v2(a,c,rq,m,1,'synthetic','short example','short');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'short prepare failed: %',r;END IF;
 r:=public.ai_shared_turn_status_v2(a,c,rq);IF r->>'responseLength'<>'short' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'length not persisted';END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,rq,m,1,'synthetic','short example','long');IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'length replay changed';END IF;
 r:=public.ai_shared_turn_cancel_v2(a,c,rq,2,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'cancel bypassed consent';END IF;
 r:=public.ai_shared_turn_cancel_v2(a,c,rq,1,true);IF r->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale cancel accepted';END IF;
 r:=public.ai_shared_turn_cancel_v2(a,c,rq,2,true);IF r->>'state'<>'cancelled' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'cancel failed';END IF;
 rq:=gen_random_uuid();PERFORM set_config('fixture.second_request',rq::text,false);
 r:=public.ai_shared_turn_prepare_v2(a,c,rq,gen_random_uuid(),3,'synthetic','medium example','medium');IF r->>'state'<>'prepared' OR r->>'revision'<>'4' THEN RAISE EXCEPTION 'second turn failed';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:=current_setting('fixture.other_chat')::uuid;rq uuid:=current_setting('fixture.second_request')::uuid;r jsonb;cl uuid;BEGIN
 r:=public.ai_shared_turn_claim_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',c,rq);IF r->>'state'<>'admitted' OR r->>'responseLength'<>'medium' THEN RAISE EXCEPTION 'claim length lost';END IF;cl:=(r->>'claim')::uuid;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,cl,'not_dispatched');IF r->>'state'<>'cancelled' OR r->>'revision'<>'5' THEN RAISE EXCEPTION 'known unused claim not settled';END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,cl,'not_dispatched');IF r->>'state'<>'cancelled' OR r->>'revision'<>'5' THEN RAISE EXCEPTION 'cancel receipt replay failed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM public.ai_messages WHERE chat_id=current_setting('fixture.other_chat')::uuid)<>2 OR EXISTS(SELECT 1 FROM public.ai_messages WHERE chat_id=current_setting('fixture.other_chat')::uuid AND role='assistant') THEN RAISE EXCEPTION 'cancel deleted user or created assistant';END IF;
 RAISE NOTICE 'SHARED_MODEL_LENGTH_CANCEL_PASS exact stored response limits, explicit unclaimed cancellation, known pre-dispatch failure, no synthetic answer';
END $f$;
