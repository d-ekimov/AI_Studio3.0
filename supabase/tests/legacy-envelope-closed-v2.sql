-- Fixture switched draft final ROLLBACK to COMMIT; no real controls.
DO $g$ BEGIN IF current_database()<>'sync_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Fixture only';END IF;END $g$;
DO $t$ BEGIN IF (SELECT mode FROM ravdic_legacy_envelope_private.control)<>'disabled' OR EXISTS(SELECT 1 FROM ravdic_legacy_envelope_private.pilot_accounts) OR has_table_privilege('authenticated','ravdic_legacy_envelope_private.control','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('anon','public.ai_legacy_chat_envelope_v2(uuid,uuid)','EXECUTE') OR has_function_privilege('anon','public.ai_legacy_chat_list_v2(uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'default closed/ACL';END IF;END $t$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"11111111-1111-4111-8111-111111111119","aal":"aal1"}',false);
DO $t$ BEGIN BEGIN PERFORM public.ai_legacy_chat_envelope_v2('11111111-1111-4111-8111-111111111111','11111111-1111-4111-8111-111111111113');RAISE EXCEPTION 'disabled opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $t$;
RESET ROLE;
UPDATE ravdic_legacy_envelope_private.control SET mode='pilot';
INSERT INTO ravdic_legacy_envelope_private.pilot_accounts VALUES('11111111-1111-4111-8111-111111111111');
-- Insert additional own metadata rows to require two keyset pages; no text messages are read.
INSERT INTO public.ai_chats(id,user_id,title) SELECT ('aaaaaaaa-aaaa-4aaa-8aaa-'||lpad(g::text,12,'0'))::uuid,'11111111-1111-4111-8111-111111111111','synthetic listing' FROM generate_series(1,22) g;

SET ROLE authenticated;
DO $t$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='11111111-1111-4111-8111-111111111113';r jsonb;l jsonb;l2 jsonb;BEGIN
 l:=public.ai_legacy_chat_list_v2(a,NULL);l2:=public.ai_legacy_chat_list_v2(a,(l->>'next_after')::uuid);IF jsonb_array_length(l->'rows')<>20 OR jsonb_array_length(l2->'rows')<>3 OR l2->'next_after'<>'null'::jsonb OR EXISTS(SELECT 1 FROM jsonb_array_elements(l->'rows') x JOIN jsonb_array_elements(l2->'rows') y ON x->>'id'=y->>'id') OR (l::text||l2::text) LIKE '%FOREIGN_FIXTURE%' OR l::text LIKE '%Synthetic question%' THEN RAISE EXCEPTION 'listing page or row scope';END IF;
 r:=public.ai_legacy_chat_envelope_v2(a,c);IF r->>'state'<>'ready' OR jsonb_array_length(r->'messages')<>2 OR r::text LIKE '%FOREIGN_FIXTURE%' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'messages') x WHERE x->>'research_job_id'='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1') OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'messages') x WHERE jsonb_array_length(x->'attachments')=1) THEN RAISE EXCEPTION 'owner envelope';END IF;
 IF public.ai_legacy_chat_envelope_v2(a,'22222222-2222-4222-8222-222222222224')<>jsonb_build_object('state','not_found') THEN RAISE EXCEPTION 'foreign chat';END IF;
 BEGIN PERFORM public.ai_legacy_chat_envelope_v2('22222222-2222-4222-8222-222222222222','22222222-2222-4222-8222-222222222224');RAISE EXCEPTION 'foreign principal';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal1"}',false);
DO $t$ BEGIN BEGIN PERFORM public.ai_legacy_chat_envelope_v2('22222222-2222-4222-8222-222222222222','22222222-2222-4222-8222-222222222224');RAISE EXCEPTION 'nonpilot accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END; END $t$;
RESET ROLE;
INSERT INTO ravdic_legacy_envelope_private.pilot_accounts VALUES('22222222-2222-4222-8222-222222222222');
SET ROLE authenticated;
DO $t$ BEGIN BEGIN PERFORM public.ai_legacy_chat_envelope_v2('22222222-2222-4222-8222-222222222222','22222222-2222-4222-8222-222222222224');RAISE EXCEPTION 'MFA bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END; END $t$;
RESET ROLE;
UPDATE auth.sessions SET aal='aal2' WHERE user_id='22222222-2222-4222-8222-222222222222';
SET ROLE authenticated;
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
DO $t$ BEGIN IF public.ai_legacy_chat_envelope_v2('22222222-2222-4222-8222-222222222222','22222222-2222-4222-8222-222222222224')->'messages'->0->>'content'<>'FOREIGN_FIXTURE' THEN RAISE EXCEPTION 'second owner MFA';END IF;END $t$;
RESET ROLE;
DELETE FROM auth.sessions WHERE user_id='11111111-1111-4111-8111-111111111111';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"11111111-1111-4111-8111-111111111119","aal":"aal1"}',false);
DO $t$ BEGIN BEGIN PERFORM public.ai_legacy_chat_envelope_v2('11111111-1111-4111-8111-111111111111','11111111-1111-4111-8111-111111111113');RAISE EXCEPTION 'revoked session accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END; RAISE NOTICE 'CLOSED_LEGACY_ENVELOPE_DRAFT_PASS default off, private control, active session, MFA, own RLS, exact refs, revoked denied'; END $t$;
RESET ROLE;
