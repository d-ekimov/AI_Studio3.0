\set ON_ERROR_STOP on
DO $f$ BEGIN IF to_regnamespace('ravdic_shared_route_private') IS NOT NULL THEN RAISE EXCEPTION 'review rollback not clean';END IF;END $f$;
\ir sync-phase-h-install-fixture.sql
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR native_multi_research_ready OR native_project_ready OR multi_memory_editor_ready OR project_file_copy_ready) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_file_copy_intents) THEN RAISE EXCEPTION 'default native research/project not closed';END IF;END $f$;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:=gen_random_uuid();b uuid:=gen_random_uuid();r uuid:=gen_random_uuid();plan jsonb:='{"historyMode":"standard","participants":[{"modelId":"gpt-6-sol","name":"GPT"},{"modelId":"gemini-3-7-flash","name":"Gemini"}],"prompt":"native fixture","sharePreviousRounds":true,"discussionMode":"independent"}';v public.multi_rounds;j public.research_jobs;BEGIN
 v:=public.multi_041_create(a,c,b,r,plan);IF v.id IS DISTINCT FROM r THEN RAISE EXCEPTION 'old native create failed';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_041_list(a,'',NULL,NULL,NULL,NULL,10) WHERE chat_id=c) OR NOT EXISTS(SELECT 1 FROM public.multi_041_restore(a,c,b,NULL,10) WHERE content='native fixture') THEN RAISE EXCEPTION 'old native list or restore failed';END IF;
 PERFORM public.multi_041_step(r,a,'stop',NULL,'{}'::jsonb);
 PERFORM public.multi_041_delete(a,ARRAY[c]);
 IF EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=c) THEN RAISE EXCEPTION 'old native delete failed';END IF;
 j:=public.research_create(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','chat',gen_random_uuid(),'synthetic legacy query','web');
 IF j.id IS NULL OR j.chat_id IS NULL OR j.native_multi_round_id IS NOT NULL THEN RAISE EXCEPTION 'old research route changed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_project_bindings) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_file_copy_intents) OR EXISTS(SELECT 1 FROM ravdic_multi_memory_editor_private.record_meta) THEN RAISE EXCEPTION 'disabled native rich data changed';END IF;END $f$;
SELECT 'SYNC_PHASE_H_NATIVE_RICH_ROLLBACK_AND_DEFAULT_DISABLED_PASS';
