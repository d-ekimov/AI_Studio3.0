-- Disable only task mutation extension. Preserve v1 workspace, phase-one read/enrollment, UUIDs, tombstones and receipts.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='10s';
DO $g$ BEGIN IF to_regclass('ravdic_workspace_identity_private.mutation_control') IS NULL OR to_regprocedure('public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb)') IS NULL OR (SELECT count(*) FROM ravdic_workspace_identity_private.mutation_control WHERE singleton)<>1 THEN RAISE EXCEPTION 'Unexpected identity mutation state; stop';END IF;END $g$;
UPDATE ravdic_workspace_identity_private.mutation_control SET mode='disabled' WHERE singleton AND mode IN('disabled','pilot');
REVOKE EXECUTE ON FUNCTION public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb) FROM authenticated;
REVOKE EXECUTE ON FUNCTION ravdic_workspace_identity_private.mutate_current(uuid,text,bigint,uuid,uuid,jsonb) FROM authenticated;
DO $g$ BEGIN IF (SELECT count(*) FROM ravdic_workspace_identity_private.mutation_control WHERE singleton AND mode='disabled')<>1 OR has_function_privilege('authenticated','public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb)','EXECUTE') OR NOT has_function_privilege('authenticated','public.ai_mobile_workspace_identity_read_v2(uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'Mutation rollback invariant';END IF;END $g$;
COMMIT;
