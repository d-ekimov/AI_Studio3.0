\set ON_ERROR_STOP on
\ir chat-branch-variant-test.sql
\ir chat-branch-pending-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_chat_branch_pending_v1(uuid,uuid,uuid),public.ai_chat_branch_turn_status_v1(uuid,uuid,uuid,uuid) TO authenticated;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rightb uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd03';rq uuid:='11111111-1111-4111-8111-111111115001';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_branch_capability_v1(a,c)->>'revision')::bigint;
 r:=public.ai_chat_branch_turn_prepare_v1(a,c,root,rq,'11111111-1111-4111-8111-111111115002',rev,'chatgpt','Pending recovery','medium');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'prepare %',r;END IF;
 r:=public.ai_chat_branch_pending_v1(a,c,root);IF r->>'state'<>'prepared' OR r->>'requestId'<>rq::text OR r->>'branchId'<>root::text THEN RAISE EXCEPTION 'pending %',r;END IF;
 r:=public.ai_chat_branch_pending_v1(a,c,rightb);IF r->>'state'<>'other_branch_pending' OR r?'requestId' THEN RAISE EXCEPTION 'other branch metadata leak %',r;END IF;
 IF public.ai_chat_branch_turn_status_v1(a,c,rightb,rq)->>'state'<>'not_found' THEN RAISE EXCEPTION 'wrong branch status';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET branch_client_writes_ready=false;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rq uuid:='11111111-1111-4111-8111-111111115001';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';BEGIN
 IF public.ai_chat_branch_dispatch_status_v1(a,s,'aal2',c,root,rq)->>'state'<>'disabled' THEN RAISE EXCEPTION 'write gate bypass';END IF;
 IF public.ai_chat_branch_turn_claim_v1(a,s,'aal2',c,root,rq)->>'state'<>'disabled' THEN RAISE EXCEPTION 'claim bypass';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rq uuid:='11111111-1111-4111-8111-111111115001';r jsonb;BEGIN
 r:=public.ai_chat_branch_turn_status_v1(a,c,root,rq);IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'recovery disabled';END IF;
 r:=public.ai_chat_branch_turn_cancel_v1(a,c,root,rq,(r->>'revision')::bigint,true);IF r->>'state'<>'cancelled' THEN RAISE EXCEPTION 'cancel after write off';END IF;
 IF public.ai_chat_branch_pending_v1(a,c,root)->>'state'<>'not_found' THEN RAISE EXCEPTION 'pending persists';END IF;
END $f$;
RESET ROLE;
SELECT 'CHAT_BRANCH_PENDING_RECOVERY_PASS' result;
