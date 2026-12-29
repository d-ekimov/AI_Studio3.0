-- PRODUCTION-SHAPED DRAFT only. Depends on disabled canonical metadata candidate.
-- New canonical list + revision-bound detail, without copying legacy payloads.
BEGIN;
CREATE FUNCTION public.ai_shared_chat_list_v2(p_expected uuid,p_after uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid; k uuid; h ravdic_shared_route_private.heads%ROWTYPE; c public.ai_chats%ROWTYPE; rows jsonb:='[]'; next_after uuid:=NULL; n integer:=0;
BEGIN
 u:=ravdic_shared_route_private.assert_metadata_owner(p_expected);
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 FOR k IN
  SELECT id FROM (
   SELECT id FROM public.ai_chats WHERE user_id=u
   UNION
   SELECT chat_id AS id FROM ravdic_shared_route_private.heads WHERE user_id=u
  ) ids WHERE p_after IS NULL OR id>p_after ORDER BY id LIMIT 21
 LOOP
  n:=n+1;IF n>20 THEN next_after:=(rows->19->>'id')::uuid;EXIT;END IF;
  h:=ravdic_shared_route_private.ensure_head(u,k);
  IF h.chat_id IS NULL THEN RETURN jsonb_build_object('state','integrity_conflict');END IF;
  IF h.state='active' THEN
   SELECT * INTO c FROM public.ai_chats WHERE id=k AND user_id=u;
   IF NOT FOUND OR length(c.title)>200 OR length(btrim(c.title))=0 OR length(c.model)>120 OR length(btrim(c.model))=0 THEN RETURN jsonb_build_object('state','integrity_conflict');END IF;
   rows:=rows||jsonb_build_array(jsonb_build_object('id',k,'state','active','revision',h.revision,'title',c.title,'model',c.model,'created_at',c.created_at,'updated_at',c.updated_at));
  ELSE
   -- Do not return old title, body, model, research or file references for deleting/deleted.
   IF h.state='deleted' AND EXISTS(SELECT 1 FROM public.ai_chats WHERE id=k AND user_id=u) THEN RETURN jsonb_build_object('state','integrity_conflict');END IF;
   rows:=rows||jsonb_build_array(jsonb_build_object('id',k,'state',h.state,'revision',h.revision));
  END IF;
 END LOOP;
 RETURN jsonb_build_object('state','ready','version',2,'rows',rows,'next_after',next_after);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_chat_list_v2(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_chat_list_v2(uuid,uuid) OWNER TO ravdic_shared_writer;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION public.ai_shared_chat_list_v2(uuid,uuid) TO authenticated;
-- Keep the existing authenticated RLS and exact v2 validation (including storage/research).
-- The head definer acquires the owner transaction lock; it is held until the outer RPC ends.
CREATE FUNCTION public.ai_shared_chat_envelope_v3(p_expected uuid,p_chat uuid,p_revision bigint DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE h jsonb; e jsonb; rev bigint; c public.ai_chats%ROWTYPE;
BEGIN
 h:=public.ai_shared_chat_head_v2(p_expected,p_chat);
 IF h->>'state'<>'active' THEN RETURN h; END IF;
 rev:=(h->>'revision')::bigint;
 IF p_revision IS NOT NULL AND p_revision<>rev THEN RETURN jsonb_build_object('state','conflict','revision',rev); END IF;
 e:=public.ai_legacy_chat_envelope_v2(p_expected,p_chat);
 IF e->>'state'='ready' THEN
  RETURN jsonb_build_object('state','ready','version',3,'revision',rev,'envelope',e);
 END IF;
 IF e->>'state'='unsupported_content' AND NOT EXISTS(SELECT 1 FROM public.ai_messages WHERE chat_id=p_chat) THEN
  SELECT * INTO c FROM public.ai_chats WHERE id=p_chat AND user_id=p_expected;
  IF FOUND AND length(c.title) BETWEEN 1 AND 200 AND length(btrim(c.title))>0 AND length(c.model) BETWEEN 1 AND 120 AND length(btrim(c.model))>0 THEN
   RETURN jsonb_build_object('state','empty','version',3,'revision',rev,'chat',jsonb_build_object('id',c.id,'title',c.title,'model',c.model,'created_at',c.created_at,'updated_at',c.updated_at));
  END IF;
 END IF;
 IF e->>'state' IN('unsupported_content','restore_limit','reference_conflict') THEN RETURN jsonb_build_object('state',e->>'state','revision',rev);END IF;
 RETURN jsonb_build_object('state','integrity_conflict','revision',rev);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_chat_envelope_v3(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_chat_envelope_v3(uuid,uuid,bigint) TO authenticated;
COMMIT;
