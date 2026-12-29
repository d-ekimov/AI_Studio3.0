\set ON_ERROR_STOP on
\ir chat-memory-linear-test.sql
\ir chat-profile-sync-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_chat_profile_read_v3(uuid,uuid[]),public.ai_chat_profile_change_v3(uuid,uuid,uuid,bigint,text,boolean,boolean,text) TO authenticated;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';BEGIN
 IF public.ai_chat_profile_read_v3(a,ARRAY[c])->>'state'<>'disabled' THEN RAISE EXCEPTION 'default enabled';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET chat_profile_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';other uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc2';rq uuid:=gen_random_uuid();r jsonb;rev bigint;BEGIN
 IF public.ai_chat_profile_read_v3(a,ARRAY[c,other])->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign mixed read';END IF;
 r:=public.ai_chat_profile_read_v3(a,ARRAY[c]);rev:=(r->'rows'->0->>'revision')::bigint;
 IF r->'rows'->0->>'pinned'<>'false' OR r->'rows'->0->>'instructionsDispatchReady'<>'false' THEN RAISE EXCEPTION 'default profile';END IF;
 r:=public.ai_chat_profile_change_v3(a,c,rq,rev,'pin',true,true,NULL);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'pin %',r;END IF;
 IF public.ai_chat_profile_change_v3(a,c,rq,rev,'pin',true,true,NULL)->>'state'<>'replayed' THEN RAISE EXCEPTION 'pin replay';END IF;
 IF public.ai_chat_profile_change_v3(a,c,gen_random_uuid(),rev,'archive',true,true,NULL)->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale archive';END IF;
 r:=public.ai_chat_profile_change_v3(a,c,gen_random_uuid(),rev+1,'archive',true,true,NULL);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'archive';END IF;
 r:=public.ai_chat_profile_change_v3(a,c,gen_random_uuid(),rev+2,'instructions',true,NULL,'Fixture instruction remains private');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'instructions';END IF;
 r:=public.ai_chat_profile_read_v3(a,ARRAY[c]);IF r->'rows'->0->>'pinned'<>'true' OR r->'rows'->0->>'archived'<>'true' OR r->'rows'->0->>'systemInstructions'<>'Fixture instruction remains private' OR r->'rows'->0->>'instructionsDispatchReady'<>'false' THEN RAISE EXCEPTION 'profile persistence %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id='cccccccc-cccc-4ccc-8ccc-ccccccccccc1') OR (SELECT count(*) FROM public.ai_messages WHERE chat_id='cccccccc-cccc-4ccc-8ccc-ccccccccccc1')<1200 THEN RAISE EXCEPTION 'archive removed history';END IF;END $f$;
SELECT 'CHAT_PROFILE_SYNC_PASS' result;
