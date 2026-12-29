\set ON_ERROR_STOP on
\ir shared-canonical-read-test.sql
ALTER TABLE auth.users ADD COLUMN deleted_at timestamptz,ADD COLUMN is_anonymous boolean NOT NULL DEFAULT false,ADD COLUMN banned_until timestamptz,ADD COLUMN email_confirmed_at timestamptz,ADD COLUMN phone_confirmed_at timestamptz;
UPDATE auth.users SET email_confirmed_at=now();
CREATE TABLE ravdic_legacy_envelope_private.control(singleton boolean PRIMARY KEY,mode text NOT NULL);
INSERT INTO ravdic_legacy_envelope_private.control VALUES(true,'pilot');
CREATE TABLE ravdic_legacy_envelope_private.pilot_accounts(user_id uuid PRIMARY KEY);
INSERT INTO ravdic_legacy_envelope_private.pilot_accounts VALUES('11111111-1111-4111-8111-111111111111');
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid NOT NULL,oauth_client_id uuid,not_after timestamptz,aal text NOT NULL);
CREATE TABLE auth.mfa_factors(user_id uuid NOT NULL,status text NOT NULL);
INSERT INTO auth.sessions VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','11111111-1111-4111-8111-111111111111',NULL,now()+interval '1 hour','aal2');
INSERT INTO auth.mfa_factors VALUES('11111111-1111-4111-8111-111111111111','verified');
\ir shared-real-text-turn-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN PERFORM public.ai_shared_turn_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa82','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa83',2,'synthetic','new input');RAISE EXCEPTION 'disabled turn allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET turn_ready=true; -- fixture only
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa82';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa83';r jsonb;BEGIN
 r:=public.ai_shared_turn_prepare_v2(a,c,rq,m,2,'synthetic','new input');IF r->>'state'<>'prepared' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'prepare failed: %',r;END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,rq,m,2,'synthetic','new input');IF r->>'state'<>'prepared' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'prepare replay failed';END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,rq,m,2,'synthetic','different input');IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed request accepted';END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,gen_random_uuid(),gen_random_uuid(),3,'synthetic','second device');IF r->>'state'<>'turn_pending' THEN RAISE EXCEPTION 'second turn accepted';END IF;
 BEGIN PERFORM public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),3,'rename','rename while pending');RAISE EXCEPTION 'rename allowed while pending';EXCEPTION WHEN serialization_failure THEN NULL;END;
 BEGIN PERFORM public.ai_shared_turn_claim_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',c,rq);RAISE EXCEPTION 'client claim allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa82';r jsonb;BEGIN
 BEGIN PERFORM public.ai_shared_turn_claim_v2(a,s,'aal1',c,rq);RAISE EXCEPTION 'wrong MFA allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'admitted' OR jsonb_array_length(r->'messages')<>2 OR r->'messages'->-1->>'content'<>'new input' THEN RAISE EXCEPTION 'claim failed: %',r;END IF;
 PERFORM set_config('fixture.claim',r->>'claim',false);
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'claimed' OR r?'messages' THEN RAISE EXCEPTION 'duplicate dispatch';END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,current_setting('fixture.claim')::uuid,'unknown');IF r->>'state'<>'unknown' THEN RAISE EXCEPTION 'unknown not recorded';END IF;
END $f$;
RESET ROLE;
UPDATE auth.sessions SET not_after=now()-interval '1 second'; -- receipt must survive logout/expiry
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa82';claim uuid:=current_setting('fixture.claim')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_turn_settle_v2(a,c,rq,gen_random_uuid(),'answered','fixture result');IF r->>'state'<>'not_found' THEN RAISE EXCEPTION 'wrong claim accepted';END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,claim,'answered','fixture result');IF r->>'state'<>'settled' OR r->>'revision'<>'4' THEN RAISE EXCEPTION 'late settlement failed: %',r;END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,claim,'answered','fixture result');IF r->>'state'<>'settled' OR r->>'revision'<>'4' THEN RAISE EXCEPTION 'replay failed';END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,claim,'answered','changed answer');IF r->>'state'<>'receipt_conflict' THEN RAISE EXCEPTION 'changed receipt accepted';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM public.ai_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>3 OR (SELECT count(*) FROM public.ai_messages WHERE role='assistant' AND content='fixture result')<>1 OR (SELECT count(*) FROM ravdic_shared_route_private.turns WHERE state='settled')<>1 THEN RAISE EXCEPTION 'physical duplication';END IF;
 IF pg_has_role('authenticated','ravdic_shared_settler','MEMBER') OR pg_has_role('service_role','ravdic_shared_settler','MEMBER') THEN RAISE EXCEPTION 'executor membership leaked';END IF;
END $f$;
-- Rich historical metadata is retained, not stripped or sent in this text-only route; failed prepare rolls back.
UPDATE ravdic_shared_route_private.control SET mode='draining';
INSERT INTO public.ai_messages(id,chat_id,role,content,attachments) VALUES(gen_random_uuid(),'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','user','rich fixture','[{"path":"synthetic"}]');
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE r jsonb;BEGIN
 r:=public.ai_shared_turn_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',gen_random_uuid(),gen_random_uuid(),4,'synthetic','reject rich');IF r->>'state'<>'unsupported_context' THEN RAISE EXCEPTION 'rich context unexpectedly accepted: %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM public.ai_messages WHERE content='reject rich') OR (SELECT revision FROM ravdic_shared_route_private.heads WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>4 THEN RAISE EXCEPTION 'unsupported context partially saved';END IF;
 RAISE NOTICE 'SHARED_REAL_TEXT_TURN_PASS one physical user/assistant, exact context and MFA, one claim, unknown late receipt, no replay charge, rich refusal atomic';
END $f$;
