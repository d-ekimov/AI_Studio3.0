\set ON_ERROR_STOP on
\ir canonical-workspace-import-v2-test.sql
\ir canonical-workspace-receipt-v2-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa78';x jsonb;BEGIN
 x:=public.ai_shared_workspace_receipt_v2(a,m);
 IF x->>'state'<>'replayed' OR x->>'mutationId'<>m::text OR x->>'appliedRevision'<>'8' OR x->>'revision'<>'10' OR jsonb_array_length(x->'payload'->'projects')<>1 THEN RAISE EXCEPTION 'exact late receipt missing %',x;END IF;
 x:=public.ai_shared_workspace_receipt_v2(a,gen_random_uuid());IF x->>'state'<>'not_found' THEN RAISE EXCEPTION 'unknown receipt fabricated';END IF;
 BEGIN PERFORM public.ai_shared_workspace_receipt_v2('22222222-2222-4222-8222-222222222222',m);RAISE EXCEPTION 'foreign receipt';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN RAISE NOTICE 'SHARED_WORKSPACE_RECEIPT_V2_PASS exact owner and mutation, current view after later changes, foreign denied';END $f$;
