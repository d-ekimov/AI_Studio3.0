-- PRODUCTION-SHAPED DRAFT only. Plain text first; no deployed provider or activation.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN turn_ready boolean NOT NULL DEFAULT false;
CREATE ROLE ravdic_shared_settler NOLOGIN NOINHERIT NOBYPASSRLS;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.fence_legacy_rows() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 -- No new executor receives table access in this draft; no caller-controlled flags.
 IF current_user IN ('ravdic_shared_writer','ravdic_shared_settler') THEN
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
 END IF;
 IF TG_TABLE_SCHEMA<>'public' THEN RAISE EXCEPTION 'Invalid history fence relation'; END IF;
 IF TG_TABLE_NAME IN ('ai_chats','ai_mobile_chat_records') THEN
  IF TG_OP<>'INSERT' THEN PERFORM ravdic_shared_route_private.assert_owner_write(OLD.user_id); END IF;
  IF TG_OP<>'DELETE' THEN PERFORM ravdic_shared_route_private.assert_owner_write(NEW.user_id); END IF;
 ELSIF TG_TABLE_NAME='ai_messages' THEN
  IF TG_OP<>'INSERT' THEN PERFORM ravdic_shared_route_private.assert_chat_write(OLD.chat_id); END IF;
  IF TG_OP<>'DELETE' THEN PERFORM ravdic_shared_route_private.assert_chat_write(NEW.chat_id); END IF;
 ELSIF TG_TABLE_NAME='research_jobs' THEN
  -- Only ordinary-chat bindings; independent multi-ИИ is not switched here.
  IF TG_OP<>'INSERT' AND OLD.chat_id IS NOT NULL THEN PERFORM ravdic_shared_route_private.assert_owner_write(OLD.user_id); END IF;
  IF TG_OP<>'DELETE' AND NEW.chat_id IS NOT NULL THEN PERFORM ravdic_shared_route_private.assert_owner_write(NEW.user_id); END IF;
 ELSE RAISE EXCEPTION 'Invalid history fence relation';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $f$;

CREATE TABLE ravdic_shared_route_private.turns (
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE, request_id uuid NOT NULL, chat_id uuid NOT NULL,
 user_message_id uuid NOT NULL, assistant_message_id uuid NOT NULL, model text NOT NULL,response_length text NOT NULL CHECK(response_length IN('short','medium','long')),
 base_revision bigint NOT NULL, prepared_revision bigint NOT NULL, prompt_digest bytea NOT NULL, context_digest bytea NOT NULL,
 state text NOT NULL CHECK(state IN ('prepared','claimed','unknown','reconcile','settled','cancelled')),
 claim_id uuid, response_digest bytea, pending_response text, settled_revision bigint,
 PRIMARY KEY(user_id,request_id)
);
CREATE UNIQUE INDEX shared_turn_one_active ON ravdic_shared_route_private.turns(user_id,chat_id) WHERE state NOT IN('settled','cancelled');
ALTER TABLE ravdic_shared_route_private.turns ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.turns FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
GRANT USAGE ON SCHEMA public,ravdic_shared_route_private TO ravdic_shared_settler;
GRANT SELECT,INSERT ON ravdic_shared_route_private.turns TO ravdic_shared_writer;
GRANT SELECT,UPDATE ON ravdic_shared_route_private.turns TO ravdic_shared_settler;
GRANT SELECT,UPDATE ON ravdic_shared_route_private.heads TO ravdic_shared_settler;
GRANT SELECT ON public.ai_chats TO ravdic_shared_settler;
GRANT UPDATE(updated_at) ON public.ai_chats TO ravdic_shared_settler;
GRANT UPDATE(model) ON public.ai_chats TO ravdic_shared_writer;
GRANT SELECT,INSERT ON public.ai_messages TO ravdic_shared_writer,ravdic_shared_settler;
CREATE POLICY shared_turn_client ON ravdic_shared_route_private.turns TO ravdic_shared_writer USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY shared_turn_client_messages ON public.ai_messages TO ravdic_shared_writer
 USING(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid()))
 WITH CHECK(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid()));
-- Service-only executor is a different NOLOGIN role. Scope is overwritten inside every service RPC.
-- No authenticated or service_role caller has membership in either dedicated executor.
CREATE FUNCTION ravdic_shared_route_private.service_owner() RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
BEGIN IF current_user<>'ravdic_shared_settler' THEN RETURN NULL;END IF;
 RETURN nullif(current_setting('ravdic.shared_service_owner',true),'')::uuid;END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.service_owner() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.service_owner() TO ravdic_shared_settler;
CREATE POLICY shared_turn_service ON ravdic_shared_route_private.turns TO ravdic_shared_settler
 USING(user_id=ravdic_shared_route_private.service_owner()) WITH CHECK(user_id=ravdic_shared_route_private.service_owner());
CREATE POLICY shared_head_service ON ravdic_shared_route_private.heads TO ravdic_shared_settler
 USING(user_id=ravdic_shared_route_private.service_owner()) WITH CHECK(user_id=ravdic_shared_route_private.service_owner());
CREATE POLICY shared_chats_service ON public.ai_chats TO ravdic_shared_settler
 USING(user_id=ravdic_shared_route_private.service_owner()) WITH CHECK(user_id=ravdic_shared_route_private.service_owner());
CREATE POLICY shared_messages_service ON public.ai_messages TO ravdic_shared_settler
 USING(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=ravdic_shared_route_private.service_owner()))
 WITH CHECK(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=ravdic_shared_route_private.service_owner()));
CREATE FUNCTION ravdic_shared_route_private.assert_prepare_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid; ready boolean;
BEGIN u:=ravdic_shared_route_private.assert_metadata_owner(p_expected);
 SELECT turn_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RAISE EXCEPTION 'Shared turns unavailable' USING ERRCODE='42501';END IF;RETURN u;END $f$;
CREATE FUNCTION ravdic_shared_route_private.assert_service_claim_owner(p_owner uuid,p_session uuid,p_aal text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE m text; ready boolean; mr boolean;
BEGIN
 SELECT mode,turn_ready,metadata_ready INTO STRICT m,ready,mr FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF m<>'pilot' OR NOT ready OR NOT mr OR p_owner IS NULL OR p_session IS NULL OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.pilot_accounts WHERE user_id=p_owner)
 OR NOT EXISTS(SELECT 1 FROM ravdic_legacy_envelope_private.control WHERE singleton AND mode='pilot')
 OR NOT EXISTS(SELECT 1 FROM ravdic_legacy_envelope_private.pilot_accounts WHERE user_id=p_owner)
 OR EXISTS(SELECT 1 FROM public.ai_mobile_chat_records WHERE user_id=p_owner)
 OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=p_owner AND u.deleted_at IS NULL AND NOT u.is_anonymous AND (u.banned_until IS NULL OR u.banned_until<=statement_timestamp()) AND (u.email_confirmed_at IS NOT NULL OR u.phone_confirmed_at IS NOT NULL))
 OR NOT EXISTS(SELECT 1 FROM auth.sessions s WHERE s.id=p_session AND s.user_id=p_owner AND s.oauth_client_id IS NULL AND (s.not_after IS NULL OR s.not_after>statement_timestamp()) AND (NOT EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=p_owner AND f.status::text='verified') OR (s.aal::text='aal2' AND p_aal='aal2')))
 THEN RAISE EXCEPTION 'Shared turn access denied' USING ERRCODE='42501'; END IF;
END $f$;
CREATE FUNCTION ravdic_shared_route_private.context_window(p_owner uuid,p_chat uuid,p_last uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE contents jsonb; good boolean; size bigint;
BEGIN
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'role',role,'content',content) ORDER BY created_at,id),'[]'),coalesce(bool_and(role IN('user','assistant') AND octet_length(content) BETWEEN 1 AND 12000 AND length(btrim(content))>0 AND attachments='[]'::jsonb AND citations='[]'::jsonb AND research_job_id IS NULL),false),coalesce(sum(octet_length(content)),0)
 INTO contents,good,size FROM (
  SELECT m.* FROM public.ai_messages m JOIN public.ai_chats c ON c.id=m.chat_id
  WHERE c.id=p_chat AND c.user_id=p_owner ORDER BY m.created_at DESC,m.id DESC LIMIT 40
 ) recent;
 IF NOT good OR size>60000 OR jsonb_array_length(contents)=0 OR contents->-1->>'id' IS DISTINCT FROM p_last::text OR contents->-1->>'role' IS DISTINCT FROM 'user' THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 RETURN jsonb_build_object('state','ready','messages',contents);
END $f$;
CREATE FUNCTION ravdic_shared_route_private.guard_pending_title() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF current_user<>'ravdic_shared_writer' OR NEW.title IS NOT DISTINCT FROM OLD.title THEN RETURN NEW;END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=OLD.user_id AND chat_id=OLD.id AND state NOT IN('settled','cancelled')) THEN RAISE EXCEPTION 'Shared turn pending' USING ERRCODE='40001';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER ravdic_shared_pending_title BEFORE UPDATE OF title ON public.ai_chats FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.guard_pending_title();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.assert_prepare_owner(uuid),ravdic_shared_route_private.assert_service_claim_owner(uuid,uuid,text),ravdic_shared_route_private.context_window(uuid,uuid,uuid),ravdic_shared_route_private.guard_pending_title() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_prepare_owner(uuid),ravdic_shared_route_private.context_window(uuid,uuid,uuid),ravdic_shared_route_private.guard_pending_title() TO ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_service_claim_owner(uuid,uuid,text),ravdic_shared_route_private.context_window(uuid,uuid,uuid) TO ravdic_shared_settler;
CREATE FUNCTION public.ai_shared_turn_prepare_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_response_length text DEFAULT 'long') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid; h ravdic_shared_route_private.heads%ROWTYPE;t ravdic_shared_route_private.turns%ROWTYPE;ctx jsonb;fp bytea;ts timestamptz;nr bigint;
BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 IF p_chat IS NULL OR p_request IS NULL OR p_message IS NULL OR p_revision IS NULL OR p_revision<1 OR p_model IS NULL OR length(btrim(p_model)) NOT BETWEEN 1 AND 120 OR length(p_model)>120 OR p_response_length IS NULL OR p_response_length NOT IN('short','medium','long') OR p_text IS NULL OR octet_length(p_text) NOT BETWEEN 1 AND 12000 OR length(btrim(p_text))=0 THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 fp:=sha256(convert_to(p_text,'UTF8'));h:=ravdic_shared_route_private.ensure_head(u,p_chat);
 IF h.chat_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF h.state<>'active' THEN RETURN jsonb_build_object('state',h.state,'revision',h.revision);END IF;
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN
  IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.response_length=p_response_length AND t.prompt_digest=fp THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;
  RETURN jsonb_build_object('state','request_conflict');
 END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending','revision',h.revision);END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 SELECT greatest(clock_timestamp(),coalesce(max(created_at)+interval '1 microsecond',clock_timestamp())) INTO ts FROM public.ai_messages WHERE chat_id=p_chat;
 nr:=h.revision+1;
 BEGIN
  INSERT INTO public.ai_messages(id,chat_id,role,content,created_at) VALUES(p_message,p_chat,'user',p_text,ts);
  ctx:=ravdic_shared_route_private.context_window(u,p_chat,p_message);
  IF ctx->>'state'<>'ready' THEN RAISE EXCEPTION 'Unsupported context' USING ERRCODE='P0002';END IF;
  UPDATE public.ai_chats SET model=p_model,updated_at=ts WHERE id=p_chat AND user_id=u;
  UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=ts WHERE user_id=u AND chat_id=p_chat;
  INSERT INTO ravdic_shared_route_private.turns(user_id,request_id,chat_id,user_message_id,assistant_message_id,model,response_length,base_revision,prepared_revision,prompt_digest,context_digest,state)
  VALUES(u,p_request,p_chat,p_message,gen_random_uuid(),p_model,p_response_length,p_revision,nr,fp,sha256(convert_to((ctx->'messages')::text,'UTF8')),'prepared');
 EXCEPTION WHEN no_data_found THEN RETURN jsonb_build_object('state','unsupported_context');WHEN unique_violation THEN RETURN jsonb_build_object('state','conflict');END;
 RETURN jsonb_build_object('state','prepared','revision',nr,'request',p_request);
END $f$;
CREATE FUNCTION public.ai_shared_turn_claim_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;ctx jsonb;claim uuid;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 PERFORM set_config('ravdic.shared_service_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=p_chat AND request_id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state<>'prepared' THEN RETURN jsonb_build_object('state',t.state);END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
 ctx:=ravdic_shared_route_private.context_window(p_owner,p_chat,t.user_message_id);
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM t.prepared_revision OR ctx->>'state' IS DISTINCT FROM 'ready' OR sha256(convert_to((ctx->'messages')::text,'UTF8')) IS DISTINCT FROM t.context_digest THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 claim:=gen_random_uuid();
 UPDATE ravdic_shared_route_private.turns SET state='claimed',claim_id=claim WHERE user_id=p_owner AND request_id=p_request;
 RETURN jsonb_build_object('state','admitted','claim',claim,'model',t.model,'responseLength',t.response_length,'messages',ctx->'messages');
END $f$;
CREATE FUNCTION public.ai_shared_turn_settle_v2(p_owner uuid,p_chat uuid,p_request uuid,p_claim uuid,p_outcome text,p_response text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;fp bytea;nr bigint;ts timestamptz;
BEGIN
 IF p_owner IS NULL OR p_claim IS NULL OR p_outcome IS NULL OR p_outcome NOT IN('unknown','answered','not_dispatched') OR (p_outcome IN('unknown','not_dispatched') AND p_response IS NOT NULL) OR (p_outcome='answered' AND (p_response IS NULL OR length(btrim(p_response))=0 OR length(p_response)>100000 OR octet_length(p_response)>400000)) THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM set_config('ravdic.shared_service_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=p_chat AND request_id=p_request AND claim_id=p_claim FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF p_outcome='not_dispatched' THEN
  IF t.state='cancelled' THEN RETURN jsonb_build_object('state','cancelled','revision',t.settled_revision);END IF;
  IF t.state<>'claimed' THEN RETURN jsonb_build_object('state',t.state);END IF;
  SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
  IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM t.prepared_revision THEN UPDATE ravdic_shared_route_private.turns SET state='reconcile' WHERE user_id=p_owner AND request_id=p_request;RETURN jsonb_build_object('state','reconcile');END IF;
  nr:=h.revision+1;UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=p_owner AND chat_id=p_chat;
  UPDATE ravdic_shared_route_private.turns SET state='cancelled',settled_revision=nr WHERE user_id=p_owner AND request_id=p_request;
  RETURN jsonb_build_object('state','cancelled','revision',nr);
 END IF;
 IF p_outcome='unknown' THEN
  IF t.state='claimed' THEN UPDATE ravdic_shared_route_private.turns SET state='unknown' WHERE user_id=p_owner AND request_id=p_request;RETURN jsonb_build_object('state','unknown');END IF;
  RETURN jsonb_build_object('state',t.state);
 END IF;
 fp:=sha256(convert_to(p_response,'UTF8'));
 IF t.state IN('settled','reconcile') THEN
  IF t.response_digest IS DISTINCT FROM fp THEN RETURN jsonb_build_object('state','receipt_conflict');END IF;
  RETURN jsonb_build_object('state',t.state,'revision',t.settled_revision);
 END IF;
 IF t.state NOT IN('claimed','unknown') THEN RETURN jsonb_build_object('state','invalid');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM t.prepared_revision OR NOT EXISTS(SELECT 1 FROM public.ai_messages WHERE chat_id=p_chat AND id=t.user_message_id) THEN
  UPDATE ravdic_shared_route_private.turns SET state='reconcile',response_digest=fp,pending_response=p_response WHERE user_id=p_owner AND request_id=p_request;
  RETURN jsonb_build_object('state','reconcile');
 END IF;
 SELECT greatest(clock_timestamp(),coalesce(max(created_at)+interval '1 microsecond',clock_timestamp())) INTO ts FROM public.ai_messages WHERE chat_id=p_chat;
 nr:=h.revision+1;
 BEGIN
  INSERT INTO public.ai_messages(id,chat_id,role,content,created_at) VALUES(t.assistant_message_id,p_chat,'assistant',p_response,ts);
  UPDATE public.ai_chats SET updated_at=ts WHERE id=p_chat AND user_id=p_owner;
  UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=ts WHERE user_id=p_owner AND chat_id=p_chat;
  UPDATE ravdic_shared_route_private.turns SET state='settled',response_digest=fp,settled_revision=nr,pending_response=NULL WHERE user_id=p_owner AND request_id=p_request;
 EXCEPTION WHEN unique_violation THEN
  UPDATE ravdic_shared_route_private.turns SET state='reconcile',response_digest=fp,pending_response=p_response WHERE user_id=p_owner AND request_id=p_request;
  RETURN jsonb_build_object('state','reconcile');
 END;
 RETURN jsonb_build_object('state','settled','revision',nr);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_turn_prepare_v2(uuid,uuid,uuid,uuid,bigint,text,text,text),public.ai_shared_turn_claim_v2(uuid,uuid,text,uuid,uuid),public.ai_shared_turn_settle_v2(uuid,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_writer,ravdic_shared_settler;
ALTER FUNCTION public.ai_shared_turn_prepare_v2(uuid,uuid,uuid,uuid,bigint,text,text,text) OWNER TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_turn_claim_v2(uuid,uuid,text,uuid,uuid) OWNER TO ravdic_shared_settler;
ALTER FUNCTION public.ai_shared_turn_settle_v2(uuid,uuid,uuid,uuid,text,text) OWNER TO ravdic_shared_settler;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_writer,ravdic_shared_settler;
GRANT EXECUTE ON FUNCTION public.ai_shared_turn_prepare_v2(uuid,uuid,uuid,uuid,bigint,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_turn_claim_v2(uuid,uuid,text,uuid,uuid),public.ai_shared_turn_settle_v2(uuid,uuid,uuid,uuid,text,text) TO service_role;
CREATE FUNCTION public.ai_shared_turn_status_v2(p_expected uuid,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;
BEGIN u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND request_id=p_request;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'model',t.model,'responseLength',t.response_length);
END $f$;
CREATE FUNCTION public.ai_shared_turn_cancel_v2(p_expected uuid,p_chat uuid,p_request uuid,p_revision bigint,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;nr bigint;
BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND request_id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state<>'prepared' THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision));END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat FOR UPDATE;
 IF p_revision IS DISTINCT FROM t.prepared_revision OR h.revision IS DISTINCT FROM t.prepared_revision OR h.state IS DISTINCT FROM 'active' THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 nr:=h.revision+1;
 -- Cancellation never deletes the user's saved prompt and never retries a provider.
 UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=u AND chat_id=p_chat;
 UPDATE ravdic_shared_route_private.turns SET state='cancelled',settled_revision=nr WHERE user_id=u AND request_id=p_request;
 RETURN jsonb_build_object('state','cancelled','revision',nr);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_turn_status_v2(uuid,uuid,uuid),public.ai_shared_turn_cancel_v2(uuid,uuid,uuid,bigint,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_writer;
GRANT UPDATE ON ravdic_shared_route_private.turns TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_turn_status_v2(uuid,uuid,uuid) OWNER TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_turn_cancel_v2(uuid,uuid,uuid,bigint,boolean) OWNER TO ravdic_shared_writer;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION public.ai_shared_turn_status_v2(uuid,uuid,uuid),public.ai_shared_turn_cancel_v2(uuid,uuid,uuid,bigint,boolean) TO authenticated;
COMMIT;
