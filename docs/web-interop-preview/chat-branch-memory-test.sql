\set ON_ERROR_STOP on
\ir chat-branch-read-fence-test.sql
\ir chat-branch-memory-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_chat_branch_memory_read_v1(uuid,uuid,uuid),public.ai_chat_branch_memory_change_v1(uuid,uuid,uuid,uuid,bigint,text,boolean,uuid,text,text,boolean) TO authenticated;
UPDATE ravdic_shared_route_private.control SET chat_branch_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rightb uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd03';rev bigint;r jsonb;rq uuid:=gen_random_uuid();BEGIN
 r:=public.ai_chat_branch_memory_read_v1(a,c,root);rev:=(r->>'revision')::bigint;IF r->>'contextReady'<>'false' OR r->>'configured'<>'false' THEN RAISE EXCEPTION 'default policy %',r;END IF;
 IF public.ai_chat_branch_memory_read_v1(a,'cccccccc-cccc-4ccc-8ccc-ccccccccccc2',root)->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign branch memory';END IF;
 r:=public.ai_chat_branch_memory_change_v1(a,c,root,rq,rev,'upsert',true,'ffffffff-ffff-4fff-8fff-ffffffffff01','fact','ROOTONLY NEBULA private root note',true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'root note %',r;END IF;
 IF public.ai_chat_branch_memory_change_v1(a,c,root,rq,rev,'upsert',true,'ffffffff-ffff-4fff-8fff-ffffffffff01','fact','ROOTONLY NEBULA private root note',true)->>'state'<>'replayed' THEN RAISE EXCEPTION 'note replay';END IF;
 IF public.ai_chat_branch_memory_change_v1(a,c,rightb,rq,rev,'upsert',true,'ffffffff-ffff-4fff-8fff-ffffffffff01','fact','ROOTONLY NEBULA private root note',true)->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'cross branch replay';END IF;
 r:=public.ai_chat_branch_memory_change_v1(a,c,rightb,gen_random_uuid(),rev+1,'upsert',true,'ffffffff-ffff-4fff-8fff-ffffffffff02','fact','RIGHTONLY branch note',true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'right note %',r;END IF;
 r:=public.ai_chat_branch_memory_change_v1(a,c,root,gen_random_uuid(),rev+2,'enable',true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'enable root %',r;END IF;
 r:=public.ai_chat_profile_change_v3(a,c,gen_random_uuid(),rev+3,'instructions',true,NULL,'Synthetic user system preference');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'instructions %',r;END IF;
 r:=public.ai_chat_branch_memory_read_v1(a,c,root);IF r::text LIKE '%RIGHTONLY%' OR r::text NOT LIKE '%ROOTONLY%' THEN RAISE EXCEPTION 'branch note mixed';END IF;
 r:=public.ai_chat_branch_turn_prepare_v1(a,c,root,gen_random_uuid(),gen_random_uuid(),rev+4,'chatgpt','NEBULA RIGHTONLY','medium');IF r->>'state'<>'unsupported_context' THEN RAISE EXCEPTION 'prompt flag bypass';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET branch_prompt_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 r:=public.ai_chat_branch_turn_prepare_v1(a,c,root,'ffffffff-ffff-4fff-8fff-ffffffffff03','ffffffff-ffff-4fff-8fff-ffffffffff04',rev,'chatgpt','NEBULA RIGHTONLY','medium');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'enhanced prepare %',r;END IF;
 r:=public.ai_chat_branch_memory_change_v1(a,c,root,gen_random_uuid(),rev+1,'delete',true,'ffffffff-ffff-4fff-8fff-ffffffffff01');IF r->>'state'<>'turn_pending' THEN RAISE EXCEPTION 'pending memory mutation admitted %',r;END IF;
END $f$;
RESET ROLE;
INSERT INTO ravdic_chat_branch_private.reserve_proof(owner_id,request_id,session_id,wallet_usage_id,context_digest)
SELECT user_id,request_id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','ffffffff-ffff-4fff-8fff-ffffffffff05',context_digest FROM ravdic_shared_route_private.turns WHERE request_id='ffffffff-ffff-4fff-8fff-ffffffffff03';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rq uuid:='ffffffff-ffff-4fff-8fff-ffffffffff03';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;cl uuid;BEGIN
 r:=public.ai_chat_branch_turn_claim_v1(a,s,'aal2',c,root,rq);
 IF r->>'state'<>'admitted' OR r->>'branchId'<>root::text THEN RAISE EXCEPTION 'branch prompt claim %',r->>'state';END IF;
 IF r->'messages'->0->>'role'<>'system' OR r->'messages'->0->>'content'<>'Synthetic user system preference' OR (SELECT count(*) FROM jsonb_array_elements(r->'messages') m WHERE m->>'role'='system')<>1 THEN RAISE EXCEPTION 'system role mismatch';END IF;
 IF jsonb_array_length(r->'messages')>40 OR r->'messages'->-1->>'content'<>'NEBULA RIGHTONLY' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'messages') m WHERE m->>'content'='Сохранённый код маяка NEBULA: зелёный маркер 742.') OR r::text NOT LIKE '%ROOTONLY%' OR r::text LIKE '%RIGHTONLY branch note%' OR r::text LIKE '%right sibling private suffix%' OR r::text LIKE '%tampered%' THEN RAISE EXCEPTION 'branch context isolation/retrieval failed';END IF;
 cl:=(r->>'claim')::uuid;r:=public.ai_chat_branch_turn_settle_v1(a,c,root,rq,cl,'not_dispatched');IF r->>'state'<>'cancelled' THEN RAISE EXCEPTION 'settle %',r;END IF;
END $f$;
RESET ROLE;
SELECT 'CHAT_BRANCH_MEMORY_INSTRUCTIONS_PASS' result;
