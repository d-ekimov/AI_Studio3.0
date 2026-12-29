\set ON_ERROR_STOP on
\ir chat-branch-turn-test.sql
\ir chat-branch-read-fence-fixture.sql
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_branch_list_v1(a,c)->>'revision')::bigint;
 r:=public.ai_shared_chat_envelope_v3(a,c,rev);
 IF r->>'state'<>'branch_required' OR r?'envelope' THEN RAISE EXCEPTION 'flat history exposed %',r;END IF;
 IF public.ai_chat_branch_required_v1(a,'cccccccc-cccc-4ccc-8ccc-ccccccccccc2') THEN RAISE EXCEPTION 'foreign branch metadata';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET chat_branch_ready=false;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';rev bigint;r jsonb;BEGIN
 rev:=(public.ai_chat_profile_read_v3(a,ARRAY[c])->'rows'->0->>'revision')::bigint;
 r:=public.ai_shared_chat_envelope_v3(a,c,rev);IF r->>'state'<>'branch_required' THEN RAISE EXCEPTION 'disabled module reopened flat read';END IF;
END $f$;
RESET ROLE;
SELECT 'CHAT_BRANCH_READ_FENCE_PASS' result;
