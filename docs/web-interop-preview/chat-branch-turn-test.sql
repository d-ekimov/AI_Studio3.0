\set ON_ERROR_STOP on
\ir chat-branch-lineage-test.sql
\ir chat-branch-turn-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_chat_branch_turn_prepare_v1(uuid,uuid,uuid,uuid,uuid,bigint,text,text,text),public.ai_chat_branch_turn_cancel_v1(uuid,uuid,uuid,uuid,bigint,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_chat_branch_turn_claim_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_chat_branch_turn_settle_v1(uuid,uuid,uuid,uuid,uuid,text,text) TO service_role;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';b uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd03';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 r:=public.ai_chat_branch_turn_prepare_v1(a,c,b,gen_random_uuid(),gen_random_uuid(),rev,'chatgpt','Right prompt','medium');IF r->>'state'<>'disabled' THEN RAISE EXCEPTION 'branch dispatch default on';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET chat_branch_dispatch_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';b uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd03';rq uuid:='eeeeeeee-eeee-4eee-8eee-eeeeeeeeee01';msg uuid:='eeeeeeee-eeee-4eee-8eee-eeeeeeeeee02';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 r:=public.ai_chat_branch_turn_prepare_v1(a,c,b,rq,msg,rev,'chatgpt','Right prompt','medium');IF r->>'state'<>'unsupported_context' THEN RAISE EXCEPTION 'enabled but unbound memory ignored %',r;END IF;
 r:=public.ai_chat_memory_change_v1(a,c,gen_random_uuid(),rev,'disable',true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'disable memory %',r;END IF;
 r:=public.ai_chat_profile_change_v3(a,c,gen_random_uuid(),rev+1,'instructions',true,NULL,'');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'clear instructions %',r;END IF;
 rev:=rev+2;
 r:=public.ai_chat_branch_turn_prepare_v1(a,c,b,rq,msg,rev,'chatgpt','Right prompt','medium');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'branch prepare %',r;END IF;
 r:=public.ai_chat_branch_turn_prepare_v1(a,c,b,rq,msg,rev,'chatgpt','Right prompt','medium');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'branch replay %',r;END IF;
 IF public.ai_chat_branch_turn_prepare_v1(a,c,'dddddddd-dddd-4ddd-8ddd-dddddddddd02',rq,msg,rev,'chatgpt','Right prompt','medium')->>'state' NOT IN('request_conflict','lineage_unverified') THEN RAISE EXCEPTION 'wrong branch replay';END IF;
 BEGIN PERFORM public.ai_shared_turn_cancel_v2(a,c,rq,rev+1,true);RAISE EXCEPTION 'old cancel bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';b uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd03';rq uuid:='eeeeeeee-eeee-4eee-8eee-eeeeeeeeee01';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;BEGIN
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'context_conflict' THEN RAISE EXCEPTION 'old claim admitted %',r;END IF;
 r:=public.ai_chat_branch_turn_claim_v1(a,s,'aal2',c,b,rq);IF r->>'state'<>'reserve_unverified' THEN RAISE EXCEPTION 'reserve bypass %',r;END IF;
END $f$;
RESET ROLE;
-- Synthetic exact reserve evidence only, no real wallet or API call.
INSERT INTO ravdic_chat_branch_private.reserve_proof(owner_id,request_id,session_id,wallet_usage_id,context_digest)
SELECT user_id,request_id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','eeeeeeee-eeee-4eee-8eee-eeeeeeeeee03',context_digest FROM ravdic_shared_route_private.turns WHERE request_id='eeeeeeee-eeee-4eee-8eee-eeeeeeeeee01';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';b uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd03';rq uuid:='eeeeeeee-eeee-4eee-8eee-eeeeeeeeee01';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';claim uuid;r jsonb;BEGIN
 r:=public.ai_chat_branch_turn_claim_v1(a,s,'aal2',c,b,rq);
 IF r->>'state'<>'admitted' OR r->'messages'->-1->>'content'<>'Right prompt' OR r::text NOT LIKE '%right sibling private suffix%' OR r::text LIKE '%left sibling private suffix%' OR r::text LIKE '%tampered%' THEN RAISE EXCEPTION 'branch claim/context %',r;END IF;
 claim:=(r->>'claim')::uuid;
 IF public.ai_chat_branch_turn_claim_v1(a,s,'aal2',c,b,rq)->>'state'<>'reserve_unverified' THEN RAISE EXCEPTION 'duplicate proof reuse';END IF;
 BEGIN PERFORM public.ai_shared_turn_settle_v2(a,c,rq,claim,'answered','Bypass answer');RAISE EXCEPTION 'old settle bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_chat_branch_turn_settle_v1(a,c,b,rq,claim,'answered','Right test response');
 IF r->>'state'<>'settled' THEN RAISE EXCEPTION 'branch settle %',r;END IF;
 r:=public.ai_chat_branch_turn_settle_v1(a,c,b,rq,claim,'answered','Right test response');IF r->>'state'<>'settled' THEN RAISE EXCEPTION 'settle replay';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';b uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd03';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 r:=public.ai_chat_branch_read_v1(a,c,b,rev,0,30);IF r->>'state'<>'ok' OR jsonb_array_length(r->'messages')<>5 OR r->'messages'->-1->>'content'<>'Right test response' OR r::text LIKE '%Bypass answer%' THEN RAISE EXCEPTION 'branch settlement membership %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_chat_branch_private.operation_guard) THEN RAISE EXCEPTION 'guard persisted';END IF;END $f$;
SELECT 'CHAT_BRANCH_TURN_PASS' result;
