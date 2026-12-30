\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_phase_c_fixture' OR current_user<>'fixture_root' THEN RAISE EXCEPTION 'fixture test only';END IF;END $guard$;
DO $t$ BEGIN
 IF EXISTS(SELECT FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR metadata_ready OR turn_ready OR delete_ready OR upload_ready OR workspace_ready) OR EXISTS(SELECT FROM ravdic_shared_route_private.pilot_accounts) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) THEN RAISE EXCEPTION 'install not disabled';END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN('ravdic_shared_writer','ravdic_shared_settler','ravdic_shared_deleter') AND (pg_has_role('postgres',oid,'SET') OR pg_has_role('postgres',oid,'USAGE') OR has_schema_privilege(rolname,'auth','USAGE') OR has_schema_privilege(rolname,'public','CREATE'))) THEN RAISE EXCEPTION 'temporary authority survived commit';END IF;
 IF (SELECT count(*) FROM public.ai_chats)<>2 OR (SELECT count(*) FROM public.ai_messages)<>2 OR (SELECT count(*) FROM public.ai_projects)<>2 OR (SELECT count(*) FROM public.ai_tasks)<>2 OR (SELECT count(*) FROM public.ai_mobile_workspace_records)<>1 OR (SELECT count(*) FROM storage.objects)<>2 THEN RAISE EXCEPTION 'synthetic existing rows changed during install';END IF;
END $t$;
BEGIN;
SELECT set_config('fixture.requester','33333333-3333-4333-8333-333333333333',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $t$ DECLARE a uuid:='33333333-3333-4333-8333-333333333333';r jsonb;BEGIN
 r:=public.ai_mobile_workspace_read_v1(a,'tasks');IF r->>'status'<>'ready' OR r->>'revision'<>'1' THEN RAISE EXCEPTION 'old read unavailable';END IF;
 r:=public.ai_mobile_workspace_write_v1(a,'tasks',1,gen_random_uuid(),'{"names":["existing mobile","another task"],"done":[]}');IF r->>'status'<>'saved' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'old write unavailable';END IF;
 BEGIN PERFORM public.ai_shared_workspace_read_v2(a);RAISE EXCEPTION 'disabled workspace opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_chat_list_v2(a);RAISE EXCEPTION 'disabled history opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
ROLLBACK;
\ir sync-phase-abc-managed-review-test.sql
SELECT 'ABC_RESTRICTED_INSTALL_COMMIT_DEFAULT_OFF_AND_OLD_ROUTE_PASS';
