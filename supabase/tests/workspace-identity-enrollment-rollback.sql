DO $g$ BEGIN IF current_database()<>'sync_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'fixture only';END IF;
 IF (SELECT mode FROM ravdic_workspace_identity_private.control)<>'disabled' OR (SELECT count(*) FROM ravdic_workspace_identity_private.heads)<>2 OR (SELECT count(*) FROM ravdic_workspace_identity_private.identities)<>6 OR (SELECT count(*) FROM public.ai_mobile_workspace_records)<>3 OR has_function_privilege('authenticated','public.ai_mobile_workspace_identity_read_v2(uuid,text)','EXECUTE') OR has_function_privilege('authenticated','public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid)','EXECUTE') THEN RAISE EXCEPTION 'Rollback did not preserve source/sidecar or revoke access'; END IF;
END $g$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"11111111-1111-4111-8111-111111111119","aal":"aal1"}',false);
DO $g$ BEGIN
 IF public.ai_mobile_workspace_read_v1('11111111-1111-4111-8111-111111111111','tasks')->>'revision'<>'2' THEN RAISE EXCEPTION 'v1 disturbed'; END IF;
 BEGIN PERFORM public.ai_mobile_workspace_identity_read_v2('11111111-1111-4111-8111-111111111111','projects'); RAISE EXCEPTION 'Rollback exposed RPC'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $g$;
RESET ROLE;
SELECT 'WORKSPACE_IDENTITY_SAFE_ROLLBACK_PASS' AS result;
