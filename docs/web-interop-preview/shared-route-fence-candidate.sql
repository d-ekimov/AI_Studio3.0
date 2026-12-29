-- PRODUCTION-SHAPED DRAFT. NOT a Supabase migration. Do not install or activate.
-- Matches observed public table columns and caller roles; no user IDs or data.
-- Blocking old writers is only a prerequisite: generation/Storage service and v2 routes are not enabled.
BEGIN;
CREATE ROLE ravdic_shared_writer NOLOGIN NOINHERIT NOBYPASSRLS;
CREATE SCHEMA ravdic_shared_route_private;
REVOKE ALL ON SCHEMA ravdic_shared_route_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ravdic_shared_route_private.control (
 singleton boolean PRIMARY KEY CHECK(singleton), mode text NOT NULL CHECK(mode IN ('disabled','pilot'))
);
INSERT INTO ravdic_shared_route_private.control VALUES(true,'disabled');
CREATE TABLE ravdic_shared_route_private.pilot_accounts (
 user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE
);
ALTER TABLE ravdic_shared_route_private.control ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.pilot_accounts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_shared_route_private FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
-- A shared gate lock orders legacy changes against a future explicit operator transition.
-- There is deliberately no function for activating pilot or granting a canonical executor here.
CREATE FUNCTION ravdic_shared_route_private.is_sealed(p_owner uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE m text;
BEGIN
 SELECT mode INTO STRICT m FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF m='disabled' OR p_owner IS NULL THEN RETURN false; END IF;
 RETURN EXISTS (SELECT 1 FROM ravdic_shared_route_private.pilot_accounts WHERE user_id=p_owner);
END $f$;
CREATE FUNCTION ravdic_shared_route_private.assert_owner_write(p_owner uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF ravdic_shared_route_private.is_sealed(p_owner) THEN
  RAISE EXCEPTION 'Shared history requires the current server route' USING ERRCODE='42501';
 END IF;
END $f$;
CREATE FUNCTION ravdic_shared_route_private.assert_chat_write(p_chat uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE owner_id uuid;
BEGIN
 SELECT user_id INTO owner_id FROM public.ai_chats WHERE id=p_chat FOR SHARE;
 -- Parent DELETE is itself fenced. A missing parent during FK cascade is not a new write.
 PERFORM ravdic_shared_route_private.assert_owner_write(owner_id);
END $f$;
CREATE FUNCTION ravdic_shared_route_private.fence_legacy_rows() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 -- No new executor receives table access in this draft; no caller-controlled flags.
 IF current_user='ravdic_shared_writer' THEN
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
CREATE TRIGGER ravdic_shared_fence_chats BEFORE INSERT OR UPDATE OR DELETE ON public.ai_chats
 FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.fence_legacy_rows();
CREATE TRIGGER ravdic_shared_fence_messages BEFORE INSERT OR UPDATE OR DELETE ON public.ai_messages
 FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.fence_legacy_rows();
CREATE TRIGGER ravdic_shared_fence_mobile BEFORE INSERT OR UPDATE OR DELETE ON public.ai_mobile_chat_records
 FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.fence_legacy_rows();
CREATE TRIGGER ravdic_shared_fence_research BEFORE INSERT OR UPDATE OR DELETE ON public.research_jobs
 FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.fence_legacy_rows();
-- Restrictive policies cover old authenticated Storage requests without changing SELECT.
-- Storage service-role bypass remains a separate integration gate; do not activate for real yet.
CREATE FUNCTION ravdic_shared_route_private.legacy_object_write_allowed(p_bucket text,p_name text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE first_part text;
BEGIN
 IF p_bucket IS DISTINCT FROM 'chat-attachments' OR split_part(p_name,'/',2) IS DISTINCT FROM 'chat' THEN RETURN true; END IF;
 first_part:=split_part(p_name,'/',1);
 IF first_part !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN true; END IF;
 RETURN NOT ravdic_shared_route_private.is_sealed(first_part::uuid);
END $f$;
CREATE POLICY ravdic_shared_fence_storage_insert ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
 WITH CHECK (ravdic_shared_route_private.legacy_object_write_allowed(bucket_id,name));
CREATE POLICY ravdic_shared_fence_storage_update ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated
 USING (ravdic_shared_route_private.legacy_object_write_allowed(bucket_id,name))
 WITH CHECK (ravdic_shared_route_private.legacy_object_write_allowed(bucket_id,name));
CREATE POLICY ravdic_shared_fence_storage_delete ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
 USING (ravdic_shared_route_private.legacy_object_write_allowed(bucket_id,name));
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_shared_route_private FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
GRANT USAGE ON SCHEMA ravdic_shared_route_private TO authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_owner_write(uuid),ravdic_shared_route_private.assert_chat_write(uuid),ravdic_shared_route_private.fence_legacy_rows() TO authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.legacy_object_write_allowed(text,text) TO authenticated;
COMMIT;
