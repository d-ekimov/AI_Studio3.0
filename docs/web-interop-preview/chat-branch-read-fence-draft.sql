-- Default-disabled read fence: old canonical envelope must never flatten registered branches.
BEGIN;
CREATE FUNCTION public.ai_chat_branch_required_v1(p_expected uuid,p_chat uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;BEGIN
 u:=ravdic_shared_route_private.assert_metadata_owner(p_expected);
 RETURN EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) AND ravdic_chat_branch_private.has_branches(u,p_chat);
END $f$;
REVOKE ALL ON FUNCTION public.ai_chat_branch_required_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_chat_branch_required_v1(uuid,uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.ai_shared_chat_envelope_v3(p_expected uuid,p_chat uuid,p_revision bigint DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE h jsonb; e jsonb; rev bigint; c public.ai_chats%ROWTYPE;
BEGIN
 h:=public.ai_shared_chat_head_v2(p_expected,p_chat);
 IF h->>'state'<>'active' THEN RETURN h; END IF;
 rev:=(h->>'revision')::bigint;
 IF p_revision IS NOT NULL AND p_revision<>rev THEN RETURN jsonb_build_object('state','conflict','revision',rev); END IF;
 IF public.ai_chat_branch_required_v1(p_expected,p_chat) THEN RETURN jsonb_build_object('state','branch_required','revision',rev); END IF;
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

ROLLBACK;
