\set ON_ERROR_STOP on
DO $f$ BEGIN IF to_regnamespace('ravdic_shared_route_private') IS NOT NULL THEN RAISE EXCEPTION 'review rollback not clean';END IF;END $f$;
\ir sync-phase-g-install-fixture.sql
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR multi_bridge_ready OR native_multi_upload_ready) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.multi_bridge) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches) THEN RAISE EXCEPTION 'default native bridge not closed';END IF;END $f$;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa4';m uuid:=gen_random_uuid();BEGIN
 UPDATE public.multi_ai_chats SET title='old multi writer' WHERE id=c;
 INSERT INTO public.multi_ai_messages(id,chat_id,role,content) VALUES(m,c,'user','old multi fixture');
 DELETE FROM public.multi_ai_messages WHERE id=m;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:=gen_random_uuid();b uuid:=gen_random_uuid();r uuid:=gen_random_uuid();plan jsonb:='{"historyMode":"standard","participants":[{"modelId":"gpt-6-sol","name":"GPT"},{"modelId":"gemini-3-7-flash","name":"Gemini"}],"prompt":"native fixture","sharePreviousRounds":true,"discussionMode":"independent"}';v public.multi_rounds;BEGIN
 v:=public.multi_041_create(a,c,b,r,plan);IF v.id IS DISTINCT FROM r THEN RAISE EXCEPTION 'old native create failed';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_041_list(a,'',NULL,NULL,NULL,NULL,10) WHERE chat_id=c) OR NOT EXISTS(SELECT 1 FROM public.multi_041_restore(a,c,b,NULL,10) WHERE content='native fixture') THEN RAISE EXCEPTION 'old native list or restore failed';END IF;
 PERFORM public.multi_041_step(r,a,'stop',NULL,'{}'::jsonb);
 PERFORM public.multi_041_delete(a,ARRAY[c]);
 IF EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=c) THEN RAISE EXCEPTION 'old native delete failed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.multi_bridge) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches) OR NOT EXISTS(SELECT 1 FROM public.multi_ai_chats WHERE title='old multi writer') THEN RAISE EXCEPTION 'closed native or old legacy data changed';END IF;END $f$;
SELECT 'SYNC_PHASE_G_NATIVE_ROLLBACK_AND_DEFAULT_DISABLED_PASS';
