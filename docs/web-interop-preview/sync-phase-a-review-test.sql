\set ON_ERROR_STOP on
DO $f$ BEGIN
 IF to_regnamespace('ravdic_shared_route_private') IS NOT NULL OR to_regrole('ravdic_shared_writer') IS NOT NULL THEN RAISE EXCEPTION 'review rollback not clean';END IF;
 IF (SELECT count(*) FROM public.ai_chats)<>2 OR (SELECT count(*) FROM public.ai_messages)<>2 THEN RAISE EXCEPTION 'legacy source changed during review';END IF;
END $f$;
\ir sync-phase-a-install-fixture.sql
DO $f$ BEGIN
 IF (SELECT mode FROM ravdic_shared_route_private.control)<>'disabled' OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.pilot_accounts) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.heads) THEN RAISE EXCEPTION 'default install not closed';END IF;
 IF pg_has_role('authenticated','ravdic_shared_writer','MEMBER') OR pg_has_role('service_role','ravdic_shared_writer','MEMBER') OR has_table_privilege('authenticated','ravdic_shared_route_private.heads','SELECT') OR has_function_privilege('anon','public.ai_shared_chat_head_v2(uuid,uuid)','execute') THEN RAISE EXCEPTION 'excess grant';END IF;
END $f$;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
UPDATE public.ai_chats SET title='old writer still works' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
DO $f$ BEGIN
 BEGIN PERFORM public.ai_shared_chat_head_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'); RAISE EXCEPTION 'disabled head accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.ai_shared_chat_list_v2('11111111-1111-4111-8111-111111111111'); RAISE EXCEPTION 'disabled list accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT title FROM public.ai_chats WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>'old writer still works' OR (SELECT count(*) FROM public.ai_messages)<>2 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.heads) THEN RAISE EXCEPTION 'old behavior or closed gate changed';END IF;
END $f$;
SELECT 'SYNC_PHASE_A_ROLLBACK_AND_DEFAULT_DISABLED_PASS';
