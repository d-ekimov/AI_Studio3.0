\set ON_ERROR_STOP on
DO $f$ BEGIN IF to_regnamespace('ravdic_shared_route_private') IS NOT NULL OR to_regrole('ravdic_shared_writer') IS NOT NULL OR to_regrole('ravdic_shared_settler') IS NOT NULL OR to_regrole('ravdic_shared_deleter') IS NOT NULL THEN RAISE EXCEPTION 'review rollback not clean';END IF;END $f$;
\ir sync-phase-b-install-fixture.sql
DO $f$ BEGIN
 IF (SELECT mode FROM ravdic_shared_route_private.control)<>'disabled' OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE metadata_ready OR turn_ready OR delete_ready OR upload_ready) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.pilot_accounts) THEN RAISE EXCEPTION 'default install not closed';END IF;
 IF pg_has_role('authenticated','ravdic_shared_writer','MEMBER') OR pg_has_role('service_role','ravdic_shared_settler','MEMBER') OR pg_has_role('service_role','ravdic_shared_deleter','MEMBER') OR has_table_privilege('authenticated','ravdic_shared_route_private.turns','SELECT') THEN RAISE EXCEPTION 'excess grant';END IF;
END $f$;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
UPDATE public.ai_chats SET title='old writer still works' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';BEGIN
 BEGIN PERFORM public.ai_shared_turn_prepare_v2(a,c,gen_random_uuid(),gen_random_uuid(),1,'chatgpt','synthetic','medium');RAISE EXCEPTION 'disabled turn accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_delete_prepare_v2(a,c,gen_random_uuid(),1,true);RAISE EXCEPTION 'disabled delete accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_upload_prepare_v2(a,c,gen_random_uuid(),1,'[]');RAISE EXCEPTION 'disabled upload accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF (SELECT count(*) FROM public.ai_chats)<>2 OR (SELECT count(*) FROM public.ai_messages)<>2 OR (SELECT count(*) FROM storage.objects)<>2 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.delete_tickets) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_batches) THEN RAISE EXCEPTION 'legacy changed or new dispatch/cleanup present';END IF;END $f$;
SELECT 'SYNC_PHASE_B_ROLLBACK_AND_DEFAULT_DISABLED_PASS';
