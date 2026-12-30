\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_phase_c_fixture' THEN RAISE EXCEPTION 'FIXTURE ONLY';END IF;END $guard$;
BEGIN;
-- Full transformed A/B/C was installed only in the disposable fixture, default disabled.
DO $t$ BEGIN
 IF has_schema_privilege('ravdic_shared_writer','auth','USAGE') OR has_schema_privilege('ravdic_shared_settler','auth','USAGE') OR has_schema_privilege('ravdic_shared_deleter','auth','USAGE') THEN RAISE EXCEPTION 'managed Auth grant changed';END IF;
 IF EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles g ON g.oid=m.grantor JOIN pg_roles u ON u.oid=m.member JOIN pg_roles r ON r.oid=m.roleid WHERE g.rolname='postgres' AND u.rolname='postgres' AND r.rolname IN('ravdic_shared_writer','ravdic_shared_settler','ravdic_shared_deleter')) THEN RAISE EXCEPTION 'temporary grant remained';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='ravdic_shared_route_private' AND p.proname='request_uid' AND p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres' AND p.pronargs=0 AND p.proconfig=ARRAY['search_path=""']) THEN RAISE EXCEPTION 'identity helper attributes';END IF;
END $t$;
-- Explicit synthetic pilot inside this rolled-back fixture transaction only.
INSERT INTO ravdic_legacy_envelope_private.pilot_accounts VALUES('33333333-3333-4333-8333-333333333333');
INSERT INTO ravdic_shared_route_private.pilot_accounts VALUES('33333333-3333-4333-8333-333333333333');
UPDATE ravdic_shared_route_private.control SET mode='pilot',metadata_ready=true;
SELECT set_config('fixture.requester','33333333-3333-4333-8333-333333333333',false),set_config('fixture.valid_session','yes',false);
SET ROLE ravdic_shared_writer;
DO $t$ BEGIN
 BEGIN PERFORM auth.uid();RAISE EXCEPTION 'direct managed Auth access unexpectedly granted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF ravdic_shared_route_private.request_uid() IS DISTINCT FROM '33333333-3333-4333-8333-333333333333'::uuid OR EXISTS(SELECT 1 FROM public.ai_chats WHERE user_id<>'33333333-3333-4333-8333-333333333333') THEN RAISE EXCEPTION 'owner wrapper RLS isolation';END IF;
END $t$;
RESET ROLE;
SET ROLE authenticated;
DO $t$
DECLARE a uuid:='33333333-3333-4333-8333-333333333333';c uuid:='cccccccc-cccc-4ccc-8ccc-cccccccccc00';r jsonb;
BEGIN
 BEGIN PERFORM ravdic_shared_route_private.request_uid();RAISE EXCEPTION 'helper exposed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','synthetic owner chat','synthetic');
 IF r->>'state'<>'saved' OR (r->>'revision')::int<>1 THEN RAISE EXCEPTION 'actual writer RPC failed %',r;END IF;
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),1,'rename','synthetic edited title');
 IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'actual writer rename failed %',r;END IF;
 r:=public.ai_shared_chat_list_v2(a);
 IF r->>'state'<>'ready' OR jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'title'<>'synthetic edited title' THEN RAISE EXCEPTION 'actual list cross-owner leak %',r;END IF;
 BEGIN PERFORM public.ai_shared_chat_list_v2('11111111-1111-4111-8111-111111111111');RAISE EXCEPTION 'wrong owner bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
ROLLBACK;
DO $t$ BEGIN IF EXISTS(SELECT FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR metadata_ready OR turn_ready OR delete_ready OR upload_ready OR workspace_ready) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.pilot_accounts) OR (SELECT count(*) FROM public.ai_chats)<>2 THEN RAISE EXCEPTION 'pilot fixture rollback';END IF;END $t$;
SELECT 'MANAGED_ABC_WRITER_ACTUAL_RPC_NO_AUTH_GRANTS_OWNER_ISOLATION_PASS';
