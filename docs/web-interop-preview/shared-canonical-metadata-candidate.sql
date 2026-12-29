-- PRODUCTION-SHAPED DRAFT only. Not in migrations; not installed.
-- Requires reviewed real route fence + dispatch drain. Disabled even if read-only preview is enabled.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN metadata_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_shared_route_private.heads (
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE, chat_id uuid NOT NULL,
 revision bigint NOT NULL CHECK(revision>0), state text NOT NULL CHECK(state IN('active','deleting','deleted')),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(user_id,chat_id)
);
CREATE TABLE ravdic_shared_route_private.metadata_receipts (
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE, request_id uuid NOT NULL, chat_id uuid NOT NULL,
 fingerprint bytea NOT NULL CHECK(octet_length(fingerprint)=32), revision bigint NOT NULL CHECK(revision>0),
 PRIMARY KEY(user_id,request_id)
);
ALTER TABLE ravdic_shared_route_private.heads ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.metadata_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.heads,ravdic_shared_route_private.metadata_receipts FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
GRANT USAGE ON SCHEMA public,auth,ravdic_shared_route_private,ravdic_legacy_envelope_private TO ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION auth.uid(),ravdic_legacy_envelope_private.assert_owner(uuid) TO ravdic_shared_writer;
GRANT SELECT,INSERT,UPDATE ON ravdic_shared_route_private.heads TO ravdic_shared_writer;
GRANT SELECT,INSERT ON ravdic_shared_route_private.metadata_receipts TO ravdic_shared_writer;
GRANT SELECT,INSERT ON public.ai_chats TO ravdic_shared_writer;
GRANT UPDATE(title,updated_at) ON public.ai_chats TO ravdic_shared_writer;
CREATE POLICY shared_metadata_head_owner ON ravdic_shared_route_private.heads TO ravdic_shared_writer
 USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY shared_metadata_receipt_owner ON ravdic_shared_route_private.metadata_receipts TO ravdic_shared_writer
 USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY shared_metadata_chat_select ON public.ai_chats FOR SELECT TO ravdic_shared_writer USING(user_id=auth.uid());
CREATE POLICY shared_metadata_chat_insert ON public.ai_chats FOR INSERT TO ravdic_shared_writer WITH CHECK(user_id=auth.uid());
CREATE POLICY shared_metadata_chat_update ON public.ai_chats FOR UPDATE TO ravdic_shared_writer USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
-- No DELETE or message rights are granted. A dedicated later route must settle messages/attachments/turns.
CREATE FUNCTION ravdic_shared_route_private.assert_metadata_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid; m text; ready boolean;
BEGIN
 u:=ravdic_legacy_envelope_private.assert_owner(p_expected);
 SELECT mode,metadata_ready INTO STRICT m,ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF u IS NULL OR u IS DISTINCT FROM p_expected OR u IS DISTINCT FROM auth.uid() OR m<>'pilot' OR NOT ready OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.pilot_accounts WHERE user_id=u) THEN RAISE EXCEPTION 'Shared history unavailable' USING ERRCODE='42501'; END IF;
 -- No silent import/overwrite of pre-existing snapshots, tombstones or mappings.
 IF EXISTS(SELECT 1 FROM public.ai_mobile_chat_records WHERE user_id=u) THEN RAISE EXCEPTION 'Shared history migration requires reconciliation' USING ERRCODE='42501'; END IF;
 RETURN u;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.assert_metadata_owner(uuid) FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_metadata_owner(uuid) TO ravdic_shared_writer;
CREATE FUNCTION ravdic_shared_route_private.ensure_head(p_owner uuid,p_chat uuid) RETURNS ravdic_shared_route_private.heads
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE h ravdic_shared_route_private.heads%ROWTYPE;
BEGIN
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF FOUND THEN RETURN h; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=p_owner) THEN RETURN NULL;END IF;
 INSERT INTO ravdic_shared_route_private.heads(user_id,chat_id,revision,state) VALUES(p_owner,p_chat,1,'active') ON CONFLICT DO NOTHING;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
 RETURN h;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.ensure_head(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.ensure_head(uuid,uuid) TO ravdic_shared_writer;
CREATE FUNCTION public.ai_shared_chat_head_v2(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid; h ravdic_shared_route_private.heads%ROWTYPE;
BEGIN
 u:=ravdic_shared_route_private.assert_metadata_owner(p_expected);
 IF p_chat IS NULL THEN RETURN jsonb_build_object('state','invalid'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 h:=ravdic_shared_route_private.ensure_head(u,p_chat);
 IF h.chat_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 RETURN jsonb_build_object('state',h.state,'revision',h.revision,'chat_id',h.chat_id);
END $f$;
CREATE FUNCTION public.ai_shared_chat_metadata_v2(p_expected uuid,p_chat uuid,p_request uuid,p_revision bigint,p_action text,p_title text,p_model text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid; h ravdic_shared_route_private.heads%ROWTYPE; rec ravdic_shared_route_private.metadata_receipts%ROWTYPE; fp bytea; next_rev bigint;
BEGIN
 u:=ravdic_shared_route_private.assert_metadata_owner(p_expected);
 IF p_chat IS NULL OR p_request IS NULL OR p_revision IS NULL OR p_revision<0 OR p_action IS NULL OR p_action NOT IN('create','rename') OR p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 200 OR length(p_title)>200 OR (p_action='create' AND (p_revision<>0 OR p_model IS NULL OR length(btrim(p_model)) NOT BETWEEN 1 AND 120 OR length(p_model)>120)) OR (p_action='rename' AND (p_revision=0 OR p_model IS NOT NULL)) THEN RETURN jsonb_build_object('state','invalid'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 fp:=sha256(convert_to(jsonb_build_array(p_chat,p_revision,p_action,p_title,p_model)::text,'UTF8'));
 h:=ravdic_shared_route_private.ensure_head(u,p_chat);
 IF h.chat_id IS NOT NULL AND h.state<>'active' THEN RETURN jsonb_build_object('state',h.state,'revision',h.revision);END IF;
 SELECT * INTO rec FROM ravdic_shared_route_private.metadata_receipts WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN
  IF rec.chat_id=p_chat AND rec.fingerprint=fp AND h.chat_id IS NOT NULL THEN RETURN jsonb_build_object('state','replayed','revision',rec.revision);END IF;
  RETURN jsonb_build_object('state','request_conflict');
 END IF;
 IF p_action='create' THEN
  IF h.chat_id IS NOT NULL THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
  BEGIN
   INSERT INTO public.ai_chats(id,user_id,title,model,created_at,updated_at) VALUES(p_chat,u,p_title,p_model,clock_timestamp(),clock_timestamp());
  EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('state','conflict');END;
  next_rev:=1;
  INSERT INTO ravdic_shared_route_private.heads(user_id,chat_id,revision,state) VALUES(u,p_chat,next_rev,'active');
 ELSE
  IF h.chat_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
  IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
  UPDATE public.ai_chats SET title=p_title,updated_at=clock_timestamp() WHERE id=p_chat AND user_id=u;
  IF NOT FOUND THEN RAISE EXCEPTION 'Shared history changed' USING ERRCODE='40001';END IF;
  next_rev:=h.revision+1;
  UPDATE ravdic_shared_route_private.heads SET revision=next_rev,updated_at=clock_timestamp() WHERE user_id=u AND chat_id=p_chat;
 END IF;
 INSERT INTO ravdic_shared_route_private.metadata_receipts(user_id,request_id,chat_id,fingerprint,revision) VALUES(u,p_request,p_chat,fp,next_rev);
 RETURN jsonb_build_object('state','saved','revision',next_rev);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_chat_head_v2(uuid,uuid),public.ai_shared_chat_metadata_v2(uuid,uuid,uuid,bigint,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_chat_head_v2(uuid,uuid) OWNER TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_chat_metadata_v2(uuid,uuid,uuid,bigint,text,text,text) OWNER TO ravdic_shared_writer;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION public.ai_shared_chat_head_v2(uuid,uuid),public.ai_shared_chat_metadata_v2(uuid,uuid,uuid,bigint,text,text,text) TO authenticated;
COMMIT;
