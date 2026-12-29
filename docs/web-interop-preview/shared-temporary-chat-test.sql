\set ON_ERROR_STOP on
\ir shared-turn-for-chat-test.sql
\ir shared-temporary-chat-candidate.sql
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;BEGIN
 r:=public.ai_shared_temporary_claim_v2(a,s,'aal2',gen_random_uuid(),repeat('a',64));IF r->>'state'<>'denied' THEN RAISE EXCEPTION 'disabled';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET temp_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaafe01';r jsonb;c uuid;BEGIN
 r:=public.ai_shared_temporary_claim_v2(a,s,'aal2',rq,repeat('a',64));IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'claim';END IF;c:=(r->>'claim')::uuid;
 r:=public.ai_shared_temporary_claim_v2(a,s,'aal2',rq,repeat('a',64));IF r->>'state'<>'claimed' THEN RAISE EXCEPTION 'replay';END IF;
 r:=public.ai_shared_temporary_claim_v2(a,s,'aal2',rq,repeat('b',64));IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed receipt';END IF;
 r:=public.ai_shared_temporary_finish_v2(a,rq,c,'response_ready');IF r->>'state'<>'recorded' THEN RAISE EXCEPTION 'finish';END IF;
 r:=public.ai_shared_temporary_claim_v2(a,s,'aal2',rq,repeat('a',64));IF r->>'state'<>'response_ready' THEN RAISE EXCEPTION 'repeat paid call allowed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF (SELECT count(*) FROM ravdic_shared_route_private.temporary_attempts)<>1 OR EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='ravdic_shared_route_private' AND table_name='temporary_attempts' AND column_name IN('prompt','messages','answer','content')) THEN RAISE EXCEPTION 'temp retained content';END IF;
 RAISE NOTICE 'SHARED_TEMPORARY_ATTEMPT_PASS single logical attempt, exact fingerprint, no prompt or response stored';
END $f$;
