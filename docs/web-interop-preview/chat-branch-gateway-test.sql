\set ON_ERROR_STOP on
\ir chat-linear-system-test.sql
\ir chat-branch-gateway-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_chat_branch_dispatch_status_v1(uuid,uuid,text,uuid,uuid,uuid) TO service_role;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 r:=public.ai_chat_branch_turn_prepare_v1(a,c,root,'11111111-1111-4111-8111-111111113001','11111111-1111-4111-8111-111111113002',rev,'chatgpt','Budget quote NEBULA','medium');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'prepare %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rq uuid:='11111111-1111-4111-8111-111111113001';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';BEGIN
 IF public.ai_chat_branch_dispatch_status_v1(a,s,'aal2',c,root,rq)->>'state'<>'disabled' THEN RAISE EXCEPTION 'gateway flag default on';END IF;
 IF public.ai_chat_branch_turn_claim_v1(a,s,'aal2',c,root,rq)->>'state'<>'disabled' THEN RAISE EXCEPTION 'claim gateway bypass';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET branch_gateway_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rq uuid:='11111111-1111-4111-8111-111111113001';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;BEGIN
 r:=public.ai_chat_branch_dispatch_status_v1(a,s,'aal2',c,root,rq);IF r->>'state'<>'prepared' OR r->>'branchId'<>root::text OR r->>'model'<>'chatgpt' OR (r->>'utf8Bytes')::int<1 OR (r->>'messageCount')::int>40 OR (r->>'systemBytes')::int<1 OR length(r->>'contextDigest')<>64 OR r?'messages' THEN RAISE EXCEPTION 'quote metadata %',r;END IF;
 IF public.ai_chat_branch_dispatch_status_v1(a,s,'aal2',c,'dddddddd-dddd-4ddd-8ddd-dddddddddd03',rq)->>'state'<>'not_found' THEN RAISE EXCEPTION 'wrong branch quote';END IF;
 IF public.ai_chat_branch_turn_claim_v1(a,s,'aal2',c,root,rq)->>'state'<>'reserve_unverified' THEN RAISE EXCEPTION 'quote does not authorize dispatch';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rev bigint;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 IF public.ai_chat_branch_turn_cancel_v1(a,c,root,'11111111-1111-4111-8111-111111113001',rev,true)->>'state'<>'cancelled' THEN RAISE EXCEPTION 'cancel quote';END IF;
END $f$;
RESET ROLE;
SELECT 'CHAT_BRANCH_GATEWAY_QUOTE_PASS' result;
