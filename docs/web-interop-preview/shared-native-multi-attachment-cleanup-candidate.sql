-- Default-disabled native Multi cleanup ticket with real Storage API acknowledgement.
BEGIN;
CREATE TABLE ravdic_shared_route_private.native_multi_cleanup_tickets(
 user_id uuid NOT NULL REFERENCES auth.users(id),chat_id uuid NOT NULL,batch_id uuid,request_id uuid NOT NULL,ticket uuid NOT NULL UNIQUE,
 kind text NOT NULL CHECK(kind IN('batch','chat')),state text NOT NULL CHECK(state IN('deleting','deleted')),
 PRIMARY KEY(user_id,request_id),CHECK((kind='batch' AND batch_id IS NOT NULL) OR (kind='chat' AND batch_id IS NULL))
);
CREATE UNIQUE INDEX native_multi_one_cleanup ON ravdic_shared_route_private.native_multi_cleanup_tickets(user_id,chat_id) WHERE state='deleting';
CREATE UNIQUE INDEX native_multi_one_chat_tombstone ON ravdic_shared_route_private.native_multi_cleanup_tickets(chat_id) WHERE kind='chat';
CREATE TABLE ravdic_shared_route_private.native_multi_cleanup_objects(
 ticket uuid NOT NULL REFERENCES ravdic_shared_route_private.native_multi_cleanup_tickets(ticket) ON DELETE CASCADE,
 path text NOT NULL,object_id uuid NOT NULL,object_version text,acknowledged boolean NOT NULL DEFAULT false,PRIMARY KEY(ticket,path)
);
ALTER TABLE ravdic_shared_route_private.native_multi_cleanup_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.native_multi_cleanup_objects ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.native_multi_cleanup_tickets,ravdic_shared_route_private.native_multi_cleanup_objects FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE chat_id=p_chat AND kind='chat')
$f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_upload_scope(p_owner uuid,p_chat uuid,p_branch uuid,p_round uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT NOT ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat)
 AND NOT EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=p_chat AND user_id<>p_owner)
 AND NOT EXISTS(SELECT 1 FROM public.multi_ai_chats c WHERE c.id=p_chat AND (c.user_id<>p_owner OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.multi_bridge mb WHERE mb.legacy_chat_id=p_chat AND mb.user_id=p_owner AND mb.branch_id=p_branch AND mb.state='active')))
 AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.multi_bridge mb WHERE mb.legacy_chat_id=p_chat AND (mb.user_id<>p_owner OR mb.branch_id<>p_branch OR mb.state<>'active'))
 AND NOT EXISTS(SELECT 1 FROM public.multi_memory_branches WHERE id=p_branch AND (user_id<>p_owner OR chat_id<>p_chat))
 AND NOT EXISTS(SELECT 1 FROM public.multi_rounds WHERE id=p_round OR (user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND status IN('ready','claimed','settlement_unknown')))
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_cleanup_frozen(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.native_multi_cleanup_frozen(uuid) TO service_role;
CREATE FUNCTION ravdic_shared_route_private.native_multi_cleanup_freeze_trigger() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE c uuid;BEGIN
 IF TG_TABLE_NAME='multi_memory_chats' THEN c:=NEW.id;ELSE c:=NEW.chat_id;END IF;
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(c) THEN RAISE EXCEPTION 'native attachment chat deleting' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER native_multi_cleanup_round_freeze BEFORE INSERT OR UPDATE ON public.multi_rounds FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_cleanup_freeze_trigger();
CREATE TRIGGER native_multi_cleanup_chat_freeze BEFORE INSERT OR UPDATE ON public.multi_memory_chats FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_cleanup_freeze_trigger();
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_delete_allowed(p_owner uuid,p_chat uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND chat_id=p_chat AND state NOT IN('consumed','cancelled'))
 AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_attachments WHERE user_id=p_owner AND chat_id=p_chat)
 AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=p_owner AND chat_id=p_chat AND kind='chat' AND (state<>'deleting' OR ticket::text IS DISTINCT FROM current_setting('ravdic.native_multi_deleting_ticket',true)))
$f$;
-- Prevent old web routes from resurrecting an exact deleted native chat or mutating during cleanup.
CREATE FUNCTION ravdic_shared_route_private.native_multi_legacy_cleanup_fence() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE old_c uuid;new_c uuid;t uuid;BEGIN
 IF TG_OP<>'INSERT' THEN
  IF TG_TABLE_NAME='multi_ai_chats' THEN old_c:=OLD.id;ELSE old_c:=OLD.chat_id;END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(old_c::text,41));
  SELECT ticket INTO t FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE chat_id=old_c AND kind='chat';
  IF FOUND AND NOT(TG_OP='DELETE' AND t::text IS NOT DISTINCT FROM current_setting('ravdic.native_multi_deleting_ticket',true)) THEN RAISE EXCEPTION 'native attachment chat deleting' USING ERRCODE='42501';END IF;
 END IF;
 IF TG_OP<>'DELETE' THEN
  IF TG_TABLE_NAME='multi_ai_chats' THEN new_c:=NEW.id;ELSE new_c:=NEW.chat_id;END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(new_c::text,41));
  IF ravdic_shared_route_private.native_multi_cleanup_frozen(new_c) THEN RAISE EXCEPTION 'native attachment chat deleting' USING ERRCODE='42501';END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;ELSE RETURN NEW;END IF;
END $f$;
CREATE TRIGGER native_multi_legacy_chat_cleanup_fence BEFORE INSERT OR UPDATE OR DELETE ON public.multi_ai_chats FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_legacy_cleanup_fence();
CREATE TRIGGER native_multi_legacy_message_cleanup_fence BEFORE INSERT OR UPDATE OR DELETE ON public.multi_ai_messages FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_legacy_cleanup_fence();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_cleanup_freeze_trigger(),ravdic_shared_route_private.native_multi_legacy_cleanup_fence() FROM PUBLIC,anon,authenticated,service_role;
-- Authenticated legacy upload routes cannot alter native-owned file paths, even during a delete.
CREATE FUNCTION ravdic_shared_route_private.native_multi_storage_mutation_allowed(p_bucket text,p_name text) RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE a uuid;c uuid;BEGIN
 IF p_bucket IS DISTINCT FROM 'chat-attachments' OR split_part(p_name,'/',2) IS DISTINCT FROM 'multi' THEN RETURN true;END IF;
 IF split_part(p_name,'/',1)!~'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR split_part(p_name,'/',3)!~'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN false;END IF;
 a:=split_part(p_name,'/',1)::uuid;c:=split_part(p_name,'/',3)::uuid;
 IF a IS DISTINCT FROM auth.uid() THEN RETURN false;END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(a::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(c::text,41));
 RETURN NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=a AND chat_id=c)
 AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_attachments WHERE user_id=a AND chat_id=c)
 AND NOT ravdic_shared_route_private.native_multi_cleanup_frozen(c)
 AND NOT (ravdic_shared_route_private.native_multi_upload_enabled() AND ravdic_shared_route_private.is_sealed(a) AND EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=c AND user_id=a));
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_storage_mutation_allowed(text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.native_multi_storage_mutation_allowed(text,text) TO authenticated;
CREATE POLICY native_multi_storage_insert_seal ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK(ravdic_shared_route_private.native_multi_storage_mutation_allowed(bucket_id,name));
CREATE POLICY native_multi_storage_update_seal ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated USING(ravdic_shared_route_private.native_multi_storage_mutation_allowed(bucket_id,name)) WITH CHECK(ravdic_shared_route_private.native_multi_storage_mutation_allowed(bucket_id,name));
CREATE POLICY native_multi_storage_delete_seal ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated USING(ravdic_shared_route_private.native_multi_storage_mutation_allowed(bucket_id,name));
CREATE FUNCTION ravdic_shared_route_private.native_multi_current_object(p_owner uuid,p_chat uuid,p_path text,p_object uuid,p_version text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE n bigint;BEGIN
 IF NOT ravdic_shared_route_private.bucket_unversioned() OR p_owner IS NULL OR p_chat IS NULL OR p_path IS NULL OR p_object IS NULL OR split_part(p_path,'/',1)<>p_owner::text OR split_part(p_path,'/',2)<>'multi' OR split_part(p_path,'/',3)<>p_chat::text OR p_path!~'^[0-9a-f-]{36}/multi/[0-9a-f-]{36}/[0-9a-f-]{36}\.(png|jpe?g|webp|pdf|txt|csv|docx|xlsx|pptx)$' THEN RETURN 'conflict';END IF;
 SELECT count(*) INTO n FROM storage.objects WHERE bucket_id='chat-attachments' AND name=p_path;
 IF n=0 THEN RETURN 'absent';END IF;
 IF n=1 AND EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=p_path AND o.archived_at IS NULL AND NOT coalesce(o.is_delete_marker,false) AND o.id=p_object AND o.version IS NOT DISTINCT FROM p_version) THEN RETURN 'present';END IF;
 RETURN 'conflict';
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_current_object(uuid,uuid,text,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.multi_041_cleanup_prepare_v2(p_expected uuid,p_chat uuid,p_batch uuid,p_request uuid,p_kind text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;batch_row ravdic_shared_route_private.native_multi_batches%ROWTYPE;t ravdic_shared_route_private.native_multi_cleanup_tickets%ROWTYPE;tk uuid;
BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_kind IS NULL OR p_kind NOT IN('chat','batch') OR (p_kind='chat' AND p_batch IS NOT NULL) OR (p_kind='batch' AND p_batch IS NULL) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF NOT ravdic_shared_route_private.bucket_unversioned() THEN RETURN jsonb_build_object('state','bucket_conflict');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 SELECT * INTO t FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=u AND request_id=p_request FOR UPDATE;
 IF FOUND THEN IF t.chat_id=p_chat AND t.kind=p_kind AND t.batch_id IS NOT DISTINCT FROM p_batch THEN RETURN jsonb_build_object('state',t.state,'ticket',t.ticket);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=u AND chat_id=p_chat AND state='deleting') THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 IF p_kind='chat' THEN
  IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
  PERFORM id FROM public.multi_rounds WHERE user_id=u AND chat_id=p_chat FOR UPDATE;
  IF EXISTS(SELECT 1 FROM public.multi_rounds r WHERE r.user_id=u AND r.chat_id=p_chat AND (r.status IN('ready','claimed','settlement_unknown') OR EXISTS(SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(r.steps)='array' THEN r.steps ELSE '[]'::jsonb END) v WHERE v->>'status' IN('preparing','sent','received','unknown')))) THEN RETURN jsonb_build_object('state','round_pending');END IF;
 ELSE
  SELECT * INTO batch_row FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=u AND chat_id=p_chat AND batch_id=p_batch FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
  IF batch_row.state='cancelled' THEN RETURN jsonb_build_object('state','deleted');END IF;
  IF batch_row.state NOT IN('prepared','ready') THEN RETURN jsonb_build_object('state','conflict');END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON i.batch_id=b.batch_id AND i.user_id=b.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND (p_kind='chat' OR b.batch_id=p_batch) AND i.state IN('claimed','unknown')) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON i.batch_id=b.batch_id AND i.user_id=b.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND (p_kind='chat' OR b.batch_id=p_batch) AND ((i.state='received' AND ravdic_shared_route_private.native_multi_current_object(u,p_chat,i.path,i.object_id,i.object_version)='conflict') OR (i.state='pending' AND EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path)))) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF p_kind='chat' AND (EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_attachments f WHERE f.user_id=u AND f.chat_id=p_chat AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON b.batch_id=i.batch_id AND b.user_id=i.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND b.round_id=f.round_id AND i.path=f.path AND i.object_id=f.object_id AND i.object_version IS NOT DISTINCT FROM f.object_version AND i.state='received'))
 OR EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND starts_with(o.name,u::text||'/multi/'||p_chat::text||'/') AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON b.batch_id=i.batch_id AND b.user_id=i.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND i.path=o.name AND i.state='received'))) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 tk:=gen_random_uuid();INSERT INTO ravdic_shared_route_private.native_multi_cleanup_tickets VALUES(u,p_chat,p_batch,p_request,tk,p_kind,'deleting');
 INSERT INTO ravdic_shared_route_private.native_multi_cleanup_objects(ticket,path,object_id,object_version)
 SELECT tk,i.path,i.object_id,i.object_version FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON i.batch_id=b.batch_id AND i.user_id=b.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND (p_kind='chat' OR b.batch_id=p_batch) AND i.state='received';
 UPDATE ravdic_shared_route_private.native_multi_batches b SET state='cancelling' WHERE b.user_id=u AND b.chat_id=p_chat AND (p_kind='chat' OR b.batch_id=p_batch) AND b.state IN('prepared','ready','consumed');
 RETURN jsonb_build_object('state','deleting','ticket',tk);
END $f$;
CREATE FUNCTION public.multi_041_cleanup_plan_v2(p_owner uuid,p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.native_multi_cleanup_tickets%ROWTYPE;paths jsonb;BEGIN
 SELECT * INTO t FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=p_owner AND ticket=p_ticket;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='deleted' THEN RETURN jsonb_build_object('state','deleted');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('path',p.path,'state',ravdic_shared_route_private.native_multi_current_object(p_owner,t.chat_id,p.path,p.object_id,p.object_version)) ORDER BY p.path),'[]') INTO paths FROM (SELECT * FROM ravdic_shared_route_private.native_multi_cleanup_objects WHERE ticket=p_ticket AND NOT acknowledged ORDER BY path LIMIT 20) p;
 RETURN jsonb_build_object('state','deleting','chat_id',t.chat_id,'paths',paths);
END $f$;
CREATE FUNCTION public.multi_041_cleanup_ack_v2(p_owner uuid,p_ticket uuid,p_path text,p_absent boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.native_multi_cleanup_tickets%ROWTYPE;o ravdic_shared_route_private.native_multi_cleanup_objects%ROWTYPE;BEGIN
 IF p_absent IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','not_verified');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));
 SELECT * INTO t FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=p_owner AND ticket=p_ticket FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='deleted' THEN RETURN jsonb_build_object('state','gone');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(t.chat_id::text,41));
 SELECT * INTO o FROM ravdic_shared_route_private.native_multi_cleanup_objects WHERE ticket=p_ticket AND path=p_path FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF ravdic_shared_route_private.native_multi_current_object(p_owner,t.chat_id,o.path,o.object_id,o.object_version)<>'absent' THEN RETURN jsonb_build_object('state','not_verified');END IF;
 UPDATE ravdic_shared_route_private.native_multi_cleanup_objects SET acknowledged=true WHERE ticket=p_ticket AND path=p_path;
 RETURN jsonb_build_object('state','gone');
END $f$;
CREATE FUNCTION public.multi_041_cleanup_finalize_v2(p_owner uuid,p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.native_multi_cleanup_tickets%ROWTYPE;n integer;BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));
 SELECT * INTO t FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=p_owner AND ticket=p_ticket FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='deleted' THEN RETURN jsonb_build_object('state','deleted');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(t.chat_id::text,41));
 IF NOT ravdic_shared_route_private.bucket_unversioned() OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_objects o WHERE o.ticket=p_ticket AND (NOT o.acknowledged OR ravdic_shared_route_private.native_multi_current_object(p_owner,t.chat_id,o.path,o.object_id,o.object_version)<>'absent')) THEN RETURN jsonb_build_object('state','deleting');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON b.batch_id=i.batch_id AND b.user_id=i.user_id WHERE b.user_id=p_owner AND b.chat_id=t.chat_id AND (t.kind='chat' OR b.batch_id=t.batch_id) AND (i.state IN('claimed','unknown') OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path) OR i.state='received' AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_objects o WHERE o.ticket=p_ticket AND o.path=i.path AND o.acknowledged))) THEN RETURN jsonb_build_object('state','deleting');END IF;
 IF t.kind='chat' AND EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND starts_with(name,p_owner::text||'/multi/'||t.chat_id::text||'/')) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF t.kind='chat' THEN DELETE FROM ravdic_shared_route_private.native_multi_attachments WHERE user_id=p_owner AND chat_id=t.chat_id;END IF;
 DELETE FROM ravdic_shared_route_private.native_multi_items i USING ravdic_shared_route_private.native_multi_batches b WHERE i.batch_id=b.batch_id AND i.user_id=b.user_id AND b.user_id=p_owner AND b.chat_id=t.chat_id AND (t.kind='chat' OR b.batch_id=t.batch_id);
 UPDATE ravdic_shared_route_private.native_multi_batches b SET state='cancelled' WHERE b.user_id=p_owner AND b.chat_id=t.chat_id AND (t.kind='chat' OR b.batch_id=t.batch_id);
 IF t.kind='chat' THEN
  PERFORM set_config('ravdic.native_multi_deleting_ticket',p_ticket::text,true);
  n:=public.multi_041_delete(p_owner,ARRAY[t.chat_id]);IF n<>1 THEN RAISE EXCEPTION 'native chat delete not confirmed';END IF;
  PERFORM set_config('ravdic.native_multi_deleting_ticket','',true);
 END IF;
 DELETE FROM ravdic_shared_route_private.native_multi_cleanup_objects WHERE ticket=p_ticket;
 UPDATE ravdic_shared_route_private.native_multi_cleanup_tickets SET state='deleted' WHERE ticket=p_ticket AND user_id=p_owner;
 RETURN jsonb_build_object('state','deleted');
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_cleanup_prepare_v2(uuid,uuid,uuid,uuid,text,boolean),public.multi_041_cleanup_plan_v2(uuid,uuid),public.multi_041_cleanup_ack_v2(uuid,uuid,text,boolean),public.multi_041_cleanup_finalize_v2(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_cleanup_prepare_v2(uuid,uuid,uuid,uuid,text,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.multi_041_cleanup_plan_v2(uuid,uuid),public.multi_041_cleanup_ack_v2(uuid,uuid,text,boolean),public.multi_041_cleanup_finalize_v2(uuid,uuid) TO service_role;
CREATE FUNCTION public.multi_041_cleanup_for_chat_v2(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.native_multi_cleanup_tickets%ROWTYPE;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT * INTO t FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=u AND chat_id=p_chat AND (state='deleting' OR kind='chat') ORDER BY (state='deleting') DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 RETURN jsonb_build_object('state',t.state,'ticket',t.ticket,'kind',t.kind,'batch',t.batch_id);
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_cleanup_for_chat_v2(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_cleanup_for_chat_v2(uuid,uuid) TO authenticated;
CREATE FUNCTION public.multi_041_cleanup_authorize_v2(p_owner uuid,p_session uuid,p_aal text,p_ticket uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 RETURN EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=p_owner AND ticket=p_ticket);
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_cleanup_authorize_v2(uuid,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_cleanup_authorize_v2(uuid,uuid,text,uuid) TO service_role;
COMMIT;
