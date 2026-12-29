\set ON_ERROR_STOP on
\ir shared-legacy-dispatch-test.sql
-- Mock only strict active-session gate already separately tested against actual closed preview.
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $f$ SELECT nullif(current_setting('fixture.requester',true),'')::uuid $f$;
CREATE SCHEMA ravdic_legacy_envelope_private;
CREATE FUNCTION ravdic_legacy_envelope_private.assert_owner(p_expected uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN IF p_expected IS DISTINCT FROM auth.uid() OR current_setting('fixture.valid_session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'denied' USING ERRCODE='42501'; END IF;RETURN p_expected;END $f$;
ALTER TABLE public.ai_chats ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_old_owner ON public.ai_chats FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
\ir shared-canonical-metadata-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN PERFORM public.ai_shared_chat_head_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');RAISE EXCEPTION 'disabled metadata route available';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
-- Test-only enablement. Old snapshot must block even this isolated candidate.
UPDATE ravdic_shared_route_private.control SET mode='pilot',metadata_ready=true;
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN PERFORM public.ai_shared_chat_head_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');RAISE EXCEPTION 'unreconciled mobile accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET mode='draining';
DELETE FROM public.ai_mobile_chat_records WHERE user_id='11111111-1111-4111-8111-111111111111'; -- synthetic only
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE r jsonb; a uuid:='11111111-1111-4111-8111-111111111111'; b uuid:='22222222-2222-4222-8222-222222222222'; c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'; n uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa71'; rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa72'; rn uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa73';BEGIN
 r:=public.ai_shared_chat_head_v2(a,c);IF r->>'revision'<>'1' THEN RAISE EXCEPTION 'seed head failed';END IF;
 r:=public.ai_shared_chat_head_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');IF r->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign head exposed';END IF;
 BEGIN PERFORM public.ai_shared_chat_head_v2(b,c);RAISE EXCEPTION 'foreign owner accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_chat_metadata_v2(a,c,rq,1,'rename','shared name');IF r->>'state'<>'saved' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'rename failed: %',r;END IF;
 r:=public.ai_shared_chat_metadata_v2(a,c,rq,1,'rename','shared name');IF r->>'state'<>'replayed' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'replay failed';END IF;
 r:=public.ai_shared_chat_metadata_v2(a,c,rq,1,'rename','different');IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed receipt accepted';END IF;
 r:=public.ai_shared_chat_metadata_v2(a,c,rn,1,'rename','stale');IF r->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale rename accepted';END IF;
 r:=public.ai_shared_chat_metadata_v2(a,n,rn,0,'create','new shared','synthetic');IF r->>'state'<>'saved' OR r->>'revision'<>'1' THEN RAISE EXCEPTION 'new chat failed: %',r;END IF;
 r:=public.ai_shared_chat_metadata_v2(a,n,rn,0,'create','new shared','synthetic');IF r->>'state'<>'replayed' THEN RAISE EXCEPTION 'new chat duplicated';END IF;
 BEGIN UPDATE public.ai_chats SET title='old direct' WHERE id=c;RAISE EXCEPTION 'old writer allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('fixture.valid_session','no',true);
 BEGIN PERFORM public.ai_shared_chat_head_v2(a,c);RAISE EXCEPTION 'expired session accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM public.ai_chats)<>3 OR (SELECT count(*) FROM public.ai_messages)<>2 OR (SELECT title FROM public.ai_chats WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>'shared name' OR (SELECT count(*) FROM ravdic_shared_route_private.metadata_receipts)<>2 THEN RAISE EXCEPTION 'canonical physical source/replay failed';END IF;
 IF has_table_privilege('ravdic_shared_writer','public.ai_chats','DELETE') OR has_table_privilege('ravdic_shared_writer','public.ai_messages','INSERT') THEN RAISE EXCEPTION 'excess writer access';END IF;
 RAISE NOTICE 'SHARED_REAL_CANONICAL_METADATA_PASS default off, strict owner gate, mobile conflict refusal, one physical chat, exact request/CAS, no message rights';
END $f$;
