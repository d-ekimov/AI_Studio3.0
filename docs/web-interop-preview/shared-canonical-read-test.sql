\set ON_ERROR_STOP on
\ir shared-canonical-metadata-test.sql
-- Existing strict legacy validator is separately tested; this mock checks chaining and exact payload.
ALTER TABLE public.ai_messages ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_old_message_owner ON public.ai_messages FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid()));
CREATE FUNCTION public.ai_legacy_chat_envelope_v2(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE payload jsonb;
BEGIN
 IF p_expected IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION 'denied' USING ERRCODE='42501';END IF;
 SELECT jsonb_agg(jsonb_build_object('id',m.id,'content',m.content) ORDER BY m.id) INTO payload FROM public.ai_messages m WHERE m.chat_id=p_chat;
 IF payload IS NULL THEN RETURN jsonb_build_object('state','unsupported_content');END IF;
 RETURN jsonb_build_object('state','ready','version',2,'messages',payload);
END $f$;
REVOKE ALL ON FUNCTION public.ai_legacy_chat_envelope_v2(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ai_legacy_chat_envelope_v2(uuid,uuid) TO authenticated;
GRANT USAGE ON SCHEMA auth TO authenticated;
\ir shared-canonical-read-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';n uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa71';r jsonb;x jsonb;BEGIN
 r:=public.ai_shared_chat_list_v2(a);IF r->>'state'<>'ready' OR jsonb_array_length(r->'rows')<>2 THEN RAISE EXCEPTION 'list mismatch: %',r;END IF;
 r:=public.ai_shared_chat_envelope_v3(a,c,2);IF r->>'state'<>'ready' OR r->>'revision'<>'2' OR r->'envelope'->'messages'->0->>'content'<>'fixture A' THEN RAISE EXCEPTION 'detail mismatch: %',r;END IF;
 r:=public.ai_shared_chat_envelope_v3(a,c,1);IF r->>'state'<>'conflict' OR r?'envelope' THEN RAISE EXCEPTION 'stale envelope exposed';END IF;
 r:=public.ai_shared_chat_envelope_v3(a,n,1);IF r->>'state'<>'empty' OR r->>'revision'<>'1' THEN RAISE EXCEPTION 'empty chat failed';END IF;
 r:=public.ai_shared_chat_envelope_v3(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',NULL);IF r->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign chat exposed';END IF;
 FOR i IN 1..21 LOOP
  r:=public.ai_shared_chat_metadata_v2(a,gen_random_uuid(),gen_random_uuid(),0,'create','synthetic page '||i,'synthetic');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'page create failed';END IF;
 END LOOP;
 r:=public.ai_shared_chat_list_v2(a);x:=public.ai_shared_chat_list_v2(a,(r->>'next_after')::uuid);
 IF jsonb_array_length(r->'rows')<>20 OR jsonb_array_length(x->'rows')<>3 OR x->>'next_after' IS NOT NULL OR EXISTS(SELECT 1 FROM jsonb_array_elements(r->'rows') x1 JOIN jsonb_array_elements(x->'rows') x2 ON x1->>'id'=x2->>'id') THEN RAISE EXCEPTION 'pagination duplicate or missing';END IF;
END $f$;
RESET ROLE;
-- Synthetic tombstone transition only; real deletion route remains absent.
UPDATE ravdic_shared_route_private.control SET mode='draining';
DELETE FROM public.ai_chats WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa71';
UPDATE ravdic_shared_route_private.heads SET state='deleted',revision=2 WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa71';
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';n uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa71';r jsonb;x jsonb;h jsonb;BEGIN
 r:=public.ai_shared_chat_list_v2(a);x:=public.ai_shared_chat_list_v2(a,(r->>'next_after')::uuid);
 SELECT value INTO h FROM jsonb_array_elements((r->'rows')||(x->'rows')) WHERE value->>'id'=n::text;
 IF h IS NULL OR h->>'state'<>'deleted' OR h?'title' OR h?'model' OR h->>'revision'<>'2' THEN RAISE EXCEPTION 'tombstone exposed content or missing';END IF;
 r:=public.ai_shared_chat_envelope_v3(a,n,1);IF r->>'state'<>'deleted' OR r?'envelope' THEN RAISE EXCEPTION 'deleted chat revived';END IF;
 RAISE NOTICE 'SHARED_CANONICAL_REVISION_READ_PASS exact owner, original payload, stale read refusal, empty chat, keyset pagination, content-free tombstone';
END $f$;
RESET ROLE;
