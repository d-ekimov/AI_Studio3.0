\set ON_ERROR_STOP on
DO $f$ BEGIN IF to_regnamespace('ravdic_shared_route_private') IS NOT NULL THEN RAISE EXCEPTION 'review rollback not clean';END IF;END $f$;
\ir sync-phase-c-install-fixture.sql
DO $f$ BEGIN IF (SELECT mode FROM ravdic_shared_route_private.control)<>'disabled' OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE workspace_ready) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_heads) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_import_map) THEN RAISE EXCEPTION 'default workspace not closed';END IF;END $f$;
SELECT set_config('fixture.requester','33333333-3333-4333-8333-333333333333',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='33333333-3333-4333-8333-333333333333';r jsonb;BEGIN
 r:=public.ai_mobile_workspace_read_v1(a,'tasks');IF r->>'status'<>'ready' OR r->>'revision'<>'1' THEN RAISE EXCEPTION 'old read closed %',r;END IF;
 r:=public.ai_mobile_workspace_write_v1(a,'tasks',1,gen_random_uuid(),'{"names":["existing mobile","another task"],"done":[]}');IF r->>'status'<>'saved' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'old write closed %',r;END IF;
 BEGIN PERFORM public.ai_shared_workspace_read_v2(a);RAISE EXCEPTION 'disabled canonical workspace allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF (SELECT count(*) FROM public.ai_projects)<>2 OR (SELECT count(*) FROM public.ai_tasks)<>2 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_heads) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_import_batches) THEN RAISE EXCEPTION 'old data changed during closed review';END IF;END $f$;
SELECT 'SYNC_PHASE_C_ROLLBACK_AND_DEFAULT_DISABLED_PASS';
