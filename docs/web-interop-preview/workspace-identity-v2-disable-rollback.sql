-- Disable only this additive identity module, preserve every task/project and enrolled identity.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='10s';
DO $g$ BEGIN IF to_regnamespace('ravdic_workspace_identity_private') IS NULL OR to_regprocedure('public.ai_mobile_workspace_identity_read_v2(uuid,text)') IS NULL OR to_regprocedure('public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid)') IS NULL THEN RAISE EXCEPTION 'Unexpected identity module state; stop';END IF;END $g$;
UPDATE ravdic_workspace_identity_private.control SET mode='disabled' WHERE singleton AND mode IN('disabled','pilot');
REVOKE EXECUTE ON FUNCTION public.ai_mobile_workspace_identity_read_v2(uuid,text),public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid) FROM authenticated;
REVOKE EXECUTE ON FUNCTION ravdic_workspace_identity_private.read_current(uuid,text),ravdic_workspace_identity_private.enroll_current(uuid,text,bigint,uuid) FROM authenticated;
REVOKE USAGE ON SCHEMA ravdic_workspace_identity_private FROM authenticated;
DO $g$ BEGIN IF (SELECT count(*) FROM ravdic_workspace_identity_private.control WHERE singleton AND mode='disabled')<>1 OR has_function_privilege('authenticated','public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid)','EXECUTE') OR has_function_privilege('authenticated','public.ai_mobile_workspace_identity_read_v2(uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'Identity rollback invariant';END IF;END $g$;
COMMIT;
