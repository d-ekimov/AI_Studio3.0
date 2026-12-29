\set ON_ERROR_STOP on
\ir chat-branch-gateway-test.sql
\ir chat-branch-variant-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_chat_branch_capability_v1(uuid,uuid),public.ai_chat_branch_variant_prepare_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,uuid,bigint,text,text,text,text,boolean),public.ai_chat_branch_variant_info_v1(uuid,uuid,uuid) TO authenticated;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rev bigint;r jsonb;BEGIN
 r:=public.ai_chat_branch_capability_v1(a,c);rev:=(r->>'revision')::bigint;IF r->>'createReady'<>'false' OR r->>'dispatchReady'<>'false' OR r->>'registered'<>'true' THEN RAISE EXCEPTION 'write capability default %',r;END IF;
 IF public.ai_chat_branch_create_v1(a,c,gen_random_uuid(),rev,gen_random_uuid(),root,NULL,'Disabled',true)->>'state'<>'disabled' THEN RAISE EXCEPTION 'branch creation bypass';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET branch_client_writes_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';child uuid:='11111111-1111-4111-8111-111111114001';createq uuid:='11111111-1111-4111-8111-111111114002';rq uuid:='11111111-1111-4111-8111-111111114003';newm uuid:='11111111-1111-4111-8111-111111114004';rev bigint;src uuid;r jsonb;oldtext text;BEGIN
 r:=public.ai_chat_branch_capability_v1(a,c);rev:=(r->>'revision')::bigint;IF r->>'createReady'<>'true' THEN RAISE EXCEPTION 'synthetic write flag';END IF;
 r:=public.ai_chat_branch_read_v1(a,c,root,rev,0,1);src:=(r->'messages'->0->>'id')::uuid;oldtext:=r->'messages'->0->>'content';
 r:=public.ai_chat_branch_variant_prepare_v1(a,c,root,src,child,createq,rq,newm,rev,'Variant','chatgpt','medium','off',false);IF r->>'state'<>'invalid' THEN RAISE EXCEPTION 'variant consent bypass';END IF;
 r:=public.ai_chat_branch_variant_prepare_v1(a,c,root,'dddddddd-dddd-4ddd-8ddd-dddddddddd12',child,createq,rq,newm,rev,'Variant','chatgpt','medium','off',true);IF r->>'state'<>'lineage_unverified' THEN RAISE EXCEPTION 'sibling source used';END IF;
 r:=public.ai_chat_branch_variant_prepare_v1(a,c,root,src,child,createq,rq,newm,rev,'Variant','chatgpt','invalid length','off',true);IF r->>'state'<>'variant_not_prepared' OR r->>'reason'<>'invalid' THEN RAISE EXCEPTION 'atomic invalid variant %',r;END IF;
 IF public.ai_chat_branch_variant_info_v1(a,c,child)->>'state'<>'not_found' THEN RAISE EXCEPTION 'partial variant';END IF;
 r:=public.ai_chat_branch_variant_prepare_v1(a,c,root,src,child,createq,rq,newm,rev,'Variant','chatgpt','medium','off',true);IF r->>'state'<>'prepared' OR r->>'revision'<>(rev+2)::text THEN RAISE EXCEPTION 'variant %',r;END IF;
 r:=public.ai_chat_branch_variant_prepare_v1(a,c,root,src,child,createq,rq,newm,rev,'Variant','chatgpt','medium','off',true);IF r->>'state'<>'replayed' THEN RAISE EXCEPTION 'variant replay %',r;END IF;
 r:=public.ai_chat_branch_variant_info_v1(a,c,child);IF r->>'sourceMessageId'<>src::text OR r->>'targetMessageId'<>newm::text THEN RAISE EXCEPTION 'variant info %',r;END IF;
 r:=public.ai_chat_branch_read_v1(a,c,child,rev+2,0,30);IF r->>'state'<>'ok' OR jsonb_array_length(r->'messages')<>1 OR r->'messages'->0->>'content'<>oldtext OR r->'messages'->0->>'id'<>newm::text THEN RAISE EXCEPTION 'visible variant prompt %',r;END IF;
 IF public.ai_chat_branch_turn_cancel_v1(a,c,child,rq,rev+2,true)->>'state'<>'cancelled' THEN RAISE EXCEPTION 'unpaid cancel';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_chat_branch_private.reserve_proof WHERE request_id='11111111-1111-4111-8111-111111114003') THEN RAISE EXCEPTION 'variant created reserve automatically';END IF;END $f$;
SELECT 'CHAT_BRANCH_VARIANT_PREPARE_PASS' result;
