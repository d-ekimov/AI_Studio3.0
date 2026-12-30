DO $g$ BEGIN IF current_database()<>'sync_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'fixture only';END IF;
 IF (SELECT mode FROM ravdic_workspace_identity_private.mutation_control)<>'disabled' OR (SELECT mode FROM ravdic_workspace_identity_private.control)<>'pilot' OR (SELECT count(*) FROM ravdic_workspace_identity_private.heads)<>3 OR (SELECT count(*) FROM ravdic_workspace_identity_private.identities)<>7 OR (SELECT count(*) FROM ravdic_workspace_identity_private.tombstones)<>2 OR (SELECT count(*) FROM ravdic_workspace_identity_private.mutation_receipts)<>10 OR (SELECT count(*) FROM public.ai_mobile_workspace_records)<>3 OR has_function_privilege('authenticated','public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb)','EXECUTE') OR NOT has_function_privilege('authenticated','public.ai_mobile_workspace_identity_read_v2(uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'Mutation rollback lost data or wrong ACL'; END IF;
END $g$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"11111111-1111-4111-8111-111111111119","aal":"aal1"}',false);
DO $g$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';BEGIN
 IF public.ai_mobile_workspace_read_v1(a,'projects')->>'revision'<>'5' OR public.ai_mobile_workspace_identity_read_v2(a,'projects')->>'status'<>'ready' THEN RAISE EXCEPTION 'Rollback altered existing feature'; END IF;
 BEGIN PERFORM public.ai_mobile_workspace_identity_mutate_v2(a,'projects',5,'40000000-0000-4000-8000-000000000105','40000000-0000-4000-8000-000000000106','{}'); RAISE EXCEPTION 'Rollback exposed RPC'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $g$;
RESET ROLE;
SELECT 'WORKSPACE_V2_MUTATION_SAFE_ROLLBACK_PASS' AS result;
