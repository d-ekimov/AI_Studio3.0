\set ON_ERROR_STOP on
\ir chat-profile-sync-test.sql
\ir chat-branch-lineage-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_chat_branch_list_v1(uuid,uuid),public.ai_chat_branch_create_v1(uuid,uuid,uuid,bigint,uuid,uuid,uuid,text,boolean),public.ai_chat_branch_read_v1(uuid,uuid,uuid,bigint,int,int) TO authenticated;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';BEGIN
 IF public.ai_chat_branch_list_v1(a,c)->>'state'<>'disabled' THEN RAISE EXCEPTION 'branch flag default ON';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET chat_branch_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 r:=public.ai_chat_branch_create_v1(a,c,gen_random_uuid(),rev,root,NULL,NULL,'Root',true);IF r->>'state'<>'lineage_unverified' THEN RAISE EXCEPTION 'unproven import accepted %',r;END IF;
 IF public.ai_chat_branch_list_v1(a,'cccccccc-cccc-4ccc-8ccc-ccccccccccc2')->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign list';END IF;
END $f$;
RESET ROLE;
-- Remove deliberately corrupt synthetic row introduced by earlier regression; not production cleanup.
UPDATE ravdic_shared_route_private.control SET mode='draining';
DELETE FROM public.ai_messages WHERE id='cccccccc-cccc-4ccc-8ccc-cccccccccc41';
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';root uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd01';leftb uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd02';rightb uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd03';rev bigint;rq uuid:=gen_random_uuid();r jsonb;anchor uuid;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 IF public.ai_chat_branch_create_v1(a,c,rq,rev,root,NULL,NULL,'Root',false)->>'state'<>'invalid' THEN RAISE EXCEPTION 'unconfirmed root';END IF;
 r:=public.ai_chat_branch_create_v1(a,c,rq,rev,root,NULL,NULL,'Root',true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'root %',r;END IF;
 IF public.ai_chat_branch_create_v1(a,c,rq,rev,root,NULL,NULL,'Root',true)->>'state'<>'replayed' THEN RAISE EXCEPTION 'root receipt';END IF;
 r:=public.ai_chat_branch_read_v1(a,c,root,rev+1,0,2);IF r->>'state'<>'ok' OR jsonb_array_length(r->'messages')<>2 OR r->>'next'<>'2' THEN RAISE EXCEPTION 'root page %',r;END IF;
 anchor:=(r->'messages'->1->>'id')::uuid;
 IF public.ai_chat_branch_create_v1(a,c,gen_random_uuid(),rev,leftb,root,anchor,'Left',true)->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale branch';END IF;
 r:=public.ai_chat_branch_create_v1(a,c,gen_random_uuid(),rev+1,leftb,root,anchor,'Left',true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'left %',r;END IF;
 r:=public.ai_chat_branch_create_v1(a,c,gen_random_uuid(),rev+2,rightb,root,anchor,'Right',true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'right %',r;END IF;
 IF public.ai_chat_branch_create_v1(a,c,gen_random_uuid(),rev+3,gen_random_uuid(),leftb,'cccccccc-cccc-4ccc-8ccc-cccccccccc11','Invalid',true)->>'state'<>'lineage_unverified' THEN RAISE EXCEPTION 'foreign anchor accepted';END IF;
 IF public.ai_chat_branch_read_v1(a,c,leftb,rev+3,0,30)->>'next' IS NOT NULL THEN RAISE EXCEPTION 'inherited prefix overflow';END IF;
 IF public.ai_chat_branch_list_v1(a,c)->>'dispatchReady'<>'false' THEN RAISE EXCEPTION 'branch dispatch enabled';END IF;
END $f$;
RESET ROLE;
-- Emulate future branch suffixes via private fixture only; no public branch dispatch or writers.
UPDATE ravdic_shared_route_private.control SET mode='draining';
INSERT INTO public.ai_messages(id,chat_id,role,content,created_at,attachments,citations) VALUES
 ('dddddddd-dddd-4ddd-8ddd-dddddddddd11','cccccccc-cccc-4ccc-8ccc-ccccccccccc1','user','left sibling private suffix',now(),'[]','[]'),
 ('dddddddd-dddd-4ddd-8ddd-dddddddddd12','cccccccc-cccc-4ccc-8ccc-ccccccccccc1','user','right sibling private suffix',now(),'[]','[]');
INSERT INTO ravdic_chat_branch_private.members SELECT '11111111-1111-4111-8111-111111111111',m.chat_id,CASE WHEN m.id='dddddddd-dddd-4ddd-8ddd-dddddddddd11' THEN 'dddddddd-dddd-4ddd-8ddd-dddddddddd02'::uuid ELSE 'dddddddd-dddd-4ddd-8ddd-dddddddddd03'::uuid END,3,m.id,ravdic_chat_branch_private.message_digest(m)
FROM public.ai_messages m WHERE m.id IN('dddddddd-dddd-4ddd-8ddd-dddddddddd11','dddddddd-dddd-4ddd-8ddd-dddddddddd12');
UPDATE ravdic_chat_branch_private.branches SET head_length=3 WHERE branch_id IN('dddddddd-dddd-4ddd-8ddd-dddddddddd02','dddddddd-dddd-4ddd-8ddd-dddddddddd03');
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';leftb uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd02';rightb uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd03';nested uuid:='dddddddd-dddd-4ddd-8ddd-dddddddddd04';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 r:=public.ai_chat_branch_read_v1(a,c,leftb,rev,0,30);IF r->>'state'<>'ok' OR jsonb_array_length(r->'messages')<>3 OR r::text NOT LIKE '%left sibling private suffix%' OR r::text LIKE '%right sibling private suffix%' THEN RAISE EXCEPTION 'left isolation %',r;END IF;
 r:=public.ai_chat_branch_read_v1(a,c,rightb,rev,0,30);IF r->>'state'<>'ok' OR r::text NOT LIKE '%right sibling private suffix%' OR r::text LIKE '%left sibling private suffix%' THEN RAISE EXCEPTION 'right isolation %',r;END IF;
 IF public.ai_chat_branch_create_v1(a,c,gen_random_uuid(),rev,nested,leftb,'dddddddd-dddd-4ddd-8ddd-dddddddddd12','Wrong sibling',true)->>'state'<>'lineage_unverified' THEN RAISE EXCEPTION 'sibling anchor accepted';END IF;
 r:=public.ai_chat_branch_create_v1(a,c,gen_random_uuid(),rev,nested,leftb,'dddddddd-dddd-4ddd-8ddd-dddddddddd11','Nested',true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'nested %',r;END IF;
 r:=public.ai_chat_branch_read_v1(a,c,nested,rev+1,0,30);IF r->>'state'<>'ok' OR r::text NOT LIKE '%left sibling private suffix%' OR r::text LIKE '%right sibling private suffix%' THEN RAISE EXCEPTION 'nested isolation %',r;END IF;
END $f$;
RESET ROLE;
-- Old linear path must stay blocked even with the new flag OFF. No partial prompt or dispatch.
UPDATE ravdic_shared_route_private.control SET chat_branch_ready=false;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';rev bigint;r jsonb;BEGIN
 r:=public.ai_chat_profile_read_v3(a,ARRAY[c]);rev:=(r->'rows'->0->>'revision')::bigint;
 r:=public.ai_shared_turn_prepare_v2(a,c,gen_random_uuid(),gen_random_uuid(),rev,'chatgpt','Do not mix siblings','medium');IF r->>'state'<>'unsupported_context' THEN RAISE EXCEPTION 'old linear path not blocked %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM public.ai_messages WHERE content='Do not mix siblings') THEN RAISE EXCEPTION 'partial prompt';END IF;END $f$;
UPDATE ravdic_shared_route_private.control SET chat_branch_ready=true,mode='draining';
UPDATE public.ai_messages SET content='tampered' WHERE id='dddddddd-dddd-4ddd-8ddd-dddddddddd11';
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';rev bigint;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 IF public.ai_chat_branch_read_v1(a,c,'dddddddd-dddd-4ddd-8ddd-dddddddddd04',rev,0,30)->>'state'<>'lineage_unverified' THEN RAISE EXCEPTION 'tampered inherited message accepted';END IF;
 IF public.ai_chat_branch_read_v1(a,c,'dddddddd-dddd-4ddd-8ddd-dddddddddd03',rev,0,30)->>'state'<>'ok' THEN RAISE EXCEPTION 'unrelated sibling affected';END IF;
END $f$;
RESET ROLE;
SELECT 'CHAT_BRANCH_LINEAGE_PASS' result;
