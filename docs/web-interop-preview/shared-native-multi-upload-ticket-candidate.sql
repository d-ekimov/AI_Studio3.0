-- Default-disabled native Multi upload ticket draft. No production changes.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN native_multi_upload_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_shared_route_private.native_multi_batches(
 user_id uuid NOT NULL REFERENCES auth.users(id),chat_id uuid NOT NULL,branch_id uuid NOT NULL,round_id uuid NOT NULL UNIQUE,
 request_id uuid NOT NULL,batch_id uuid NOT NULL UNIQUE,fingerprint bytea NOT NULL,state text NOT NULL CHECK(state IN('prepared','ready','consumed','cancelling','cancelled')),
 PRIMARY KEY(user_id,request_id)
);
CREATE UNIQUE INDEX native_multi_one_upload ON ravdic_shared_route_private.native_multi_batches(user_id,chat_id,branch_id) WHERE state NOT IN('consumed','cancelled');
CREATE TABLE ravdic_shared_route_private.native_multi_items(
 user_id uuid NOT NULL,batch_id uuid NOT NULL REFERENCES ravdic_shared_route_private.native_multi_batches(batch_id) ON DELETE CASCADE,item_id uuid NOT NULL,ordinal int NOT NULL,
 path text NOT NULL UNIQUE,name text NOT NULL,mime text NOT NULL,size bigint NOT NULL,sha text NOT NULL,state text NOT NULL CHECK(state IN('pending','claimed','unknown','received')),claim_id uuid,object_id uuid,object_version text,
 PRIMARY KEY(batch_id,item_id),UNIQUE(batch_id,ordinal)
);
ALTER TABLE ravdic_shared_route_private.native_multi_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.native_multi_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.native_multi_batches,ravdic_shared_route_private.native_multi_items FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.native_multi_upload_enabled() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce((SELECT native_multi_upload_ready AND native_multi_attachments_ready FROM ravdic_shared_route_private.control WHERE singleton),false) AND ravdic_shared_route_private.bucket_unversioned()
$f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_upload_scope(p_owner uuid,p_chat uuid,p_branch uuid,p_round uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT NOT EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=p_chat AND user_id<>p_owner)
 AND NOT EXISTS(SELECT 1 FROM public.multi_ai_chats c WHERE c.id=p_chat AND (c.user_id<>p_owner OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.multi_bridge mb WHERE mb.legacy_chat_id=p_chat AND mb.user_id=p_owner AND mb.branch_id=p_branch AND mb.state='active')))
 AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.multi_bridge mb WHERE mb.legacy_chat_id=p_chat AND (mb.user_id<>p_owner OR mb.branch_id<>p_branch OR mb.state<>'active'))
 AND NOT EXISTS(SELECT 1 FROM public.multi_memory_branches WHERE id=p_branch AND (user_id<>p_owner OR chat_id<>p_chat))
 AND NOT EXISTS(SELECT 1 FROM public.multi_rounds WHERE id=p_round OR (user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND status IN('ready','claimed','settlement_unknown')))
$f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_batch_result(p_owner uuid,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_batches%ROWTYPE;items jsonb;BEGIN
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND batch_id=p_batch;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('item',item_id,'name',name,'mime',mime,'size',size,'state',state) ORDER BY ordinal),'[]') INTO items FROM ravdic_shared_route_private.native_multi_items WHERE user_id=p_owner AND batch_id=p_batch;
 RETURN jsonb_build_object('state',b.state,'batch',b.batch_id,'chatId',b.chat_id,'branchId',b.branch_id,'roundId',b.round_id,'items',items);
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_upload_enabled(),ravdic_shared_route_private.native_multi_upload_scope(uuid,uuid,uuid,uuid),ravdic_shared_route_private.native_multi_batch_result(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.multi_041_upload_prepare_v2(p_expected uuid,p_chat uuid,p_branch uuid,p_round uuid,p_request uuid,p_files jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;b ravdic_shared_route_private.native_multi_batches%ROWTYPE;f jsonb;fp bytea;bid uuid;iid uuid;ord int:=0;total bigint:=0;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 IF NOT ravdic_shared_route_private.native_multi_upload_enabled() THEN RAISE EXCEPTION 'Native Multi upload unavailable' USING ERRCODE='42501';END IF;
 IF p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_request IS NULL OR jsonb_typeof(p_files) IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF jsonb_array_length(p_files) NOT BETWEEN 1 AND 4 THEN RETURN jsonb_build_object('state','invalid');END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_files) LOOP IF NOT ravdic_shared_route_private.upload_descriptor_valid(f) THEN RETURN jsonb_build_object('state','invalid');END IF;total:=total+(f->>'size')::bigint;END LOOP;
 IF total>20971520 THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 fp:=sha256(convert_to(p_files::text,'UTF8'));
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN IF b.chat_id=p_chat AND b.branch_id=p_branch AND b.round_id=p_round AND b.fingerprint=fp THEN RETURN ravdic_shared_route_private.native_multi_batch_result(u,b.batch_id);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 IF NOT ravdic_shared_route_private.native_multi_upload_scope(u,p_chat,p_branch,p_round) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE round_id=p_round) THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=u AND chat_id=p_chat AND branch_id=p_branch AND state NOT IN('consumed','cancelled')) THEN RETURN jsonb_build_object('state','upload_pending');END IF;
 bid:=gen_random_uuid();INSERT INTO ravdic_shared_route_private.native_multi_batches VALUES(u,p_chat,p_branch,p_round,p_request,bid,fp,'prepared');
 FOR f IN SELECT value FROM jsonb_array_elements(p_files) LOOP
  ord:=ord+1;iid:=gen_random_uuid();INSERT INTO ravdic_shared_route_private.native_multi_items(user_id,batch_id,item_id,ordinal,path,name,mime,size,sha,state) VALUES(u,bid,iid,ord,u::text||'/multi/'||p_chat::text||'/'||iid::text||'.'||(f->>'ext'),f->>'name',f->>'mime',(f->>'size')::bigint,f->>'sha256','pending');
 END LOOP;
 RETURN ravdic_shared_route_private.native_multi_batch_result(u,bid);
END $f$;
CREATE FUNCTION public.multi_041_upload_status_v2(p_expected uuid,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;BEGIN u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);IF NOT ravdic_shared_route_private.native_multi_upload_enabled() THEN RAISE EXCEPTION 'Native Multi upload unavailable' USING ERRCODE='42501';END IF;RETURN ravdic_shared_route_private.native_multi_batch_result(u,p_batch);END $f$;
CREATE FUNCTION public.multi_041_upload_inspect_v2(p_owner uuid,p_session uuid,p_aal text,p_batch uuid,p_item uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE i ravdic_shared_route_private.native_multi_items%ROWTYPE;b ravdic_shared_route_private.native_multi_batches%ROWTYPE;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF NOT ravdic_shared_route_private.native_multi_upload_enabled() THEN RETURN jsonb_build_object('state','denied');END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND batch_id=p_batch;
 SELECT * INTO i FROM ravdic_shared_route_private.native_multi_items WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;
 IF i.item_id IS NULL OR b.batch_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.state NOT IN('prepared','ready') THEN RETURN jsonb_build_object('state',b.state);END IF;
 RETURN jsonb_build_object('state',i.state,'chat',b.chat_id,'path',i.path,'name',i.name,'mime',i.mime,'size',i.size,'sha256',i.sha,'claim',i.claim_id);
END $f$;
CREATE FUNCTION public.multi_041_upload_claim_v2(p_owner uuid,p_session uuid,p_aal text,p_batch uuid,p_item uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_batches%ROWTYPE;i ravdic_shared_route_private.native_multi_items%ROWTYPE;cl uuid;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF NOT ravdic_shared_route_private.native_multi_upload_enabled() THEN RETURN jsonb_build_object('state','denied');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND batch_id=p_batch FOR UPDATE;
 SELECT * INTO i FROM ravdic_shared_route_private.native_multi_items WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item FOR UPDATE;
 IF b.batch_id IS NULL OR i.item_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(b.chat_id::text,41));
 IF b.state<>'prepared' THEN RETURN jsonb_build_object('state',b.state);END IF;
 IF i.state<>'pending' THEN RETURN jsonb_build_object('state',i.state);END IF;
 IF NOT ravdic_shared_route_private.native_multi_upload_scope(p_owner,b.chat_id,b.branch_id,b.round_id) OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path) THEN RETURN jsonb_build_object('state','conflict');END IF;
 cl:=gen_random_uuid();UPDATE ravdic_shared_route_private.native_multi_items SET state='claimed',claim_id=cl WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;
 RETURN jsonb_build_object('state','admitted','claim',cl,'chat',b.chat_id,'path',i.path,'mime',i.mime,'size',i.size,'sha256',i.sha);
END $f$;
CREATE FUNCTION public.multi_041_upload_ack_v2(p_owner uuid,p_batch uuid,p_item uuid,p_claim uuid,p_outcome text,p_sha text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_batches%ROWTYPE;i ravdic_shared_route_private.native_multi_items%ROWTYPE;o storage.objects%ROWTYPE;
BEGIN
 IF p_owner IS NULL OR p_claim IS NULL OR p_outcome IS NULL OR p_outcome NOT IN('received','unknown','not_sent') THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND batch_id=p_batch FOR UPDATE;
 SELECT * INTO i FROM ravdic_shared_route_private.native_multi_items WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item AND claim_id=p_claim FOR UPDATE;
 IF b.batch_id IS NULL OR i.item_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF i.state='received' THEN RETURN jsonb_build_object('state','received');END IF;
 IF b.state<>'prepared' OR i.state NOT IN('claimed','unknown') THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF p_outcome='unknown' THEN UPDATE ravdic_shared_route_private.native_multi_items SET state='unknown' WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;RETURN jsonb_build_object('state','unknown');END IF;
 IF p_outcome='not_sent' THEN
  IF i.state<>'claimed' OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path) THEN RETURN jsonb_build_object('state','unknown');END IF;
  UPDATE ravdic_shared_route_private.native_multi_items SET state='pending',claim_id=NULL WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;RETURN jsonb_build_object('state','pending');
 END IF;
 IF p_sha IS DISTINCT FROM i.sha OR NOT ravdic_shared_route_private.bucket_unversioned() THEN RETURN jsonb_build_object('state','not_verified');END IF;
 SELECT * INTO o FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path AND archived_at IS NULL AND NOT coalesce(is_delete_marker,false) AND metadata->>'mimetype'=i.mime AND CASE WHEN metadata->>'size'~'^[0-9]{1,8}$' THEN (metadata->>'size')::bigint=i.size ELSE false END;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_verified');END IF;
 UPDATE ravdic_shared_route_private.native_multi_items SET state='received',object_id=o.id,object_version=o.version WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;
 IF NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items WHERE user_id=p_owner AND batch_id=p_batch AND state<>'received') THEN UPDATE ravdic_shared_route_private.native_multi_batches SET state='ready' WHERE user_id=p_owner AND batch_id=p_batch;END IF;
 RETURN jsonb_build_object('state','received');
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_upload_prepare_v2(uuid,uuid,uuid,uuid,uuid,jsonb),public.multi_041_upload_status_v2(uuid,uuid),public.multi_041_upload_inspect_v2(uuid,uuid,text,uuid,uuid),public.multi_041_upload_claim_v2(uuid,uuid,text,uuid,uuid),public.multi_041_upload_ack_v2(uuid,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_upload_prepare_v2(uuid,uuid,uuid,uuid,uuid,jsonb),public.multi_041_upload_status_v2(uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.multi_041_upload_inspect_v2(uuid,uuid,text,uuid,uuid),public.multi_041_upload_claim_v2(uuid,uuid,text,uuid,uuid),public.multi_041_upload_ack_v2(uuid,uuid,uuid,uuid,text,text) TO service_role;
CREATE OR REPLACE FUNCTION public.multi_041_attachment_proof_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_attempt uuid,p_path text,p_name text,p_mime text,p_size bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.native_multi_attachments%ROWTYPE;ready boolean;d jsonb;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT native_multi_attachments_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.bucket_unversioned() OR p_owner IS NULL OR p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_attempt IS NULL OR p_path IS NULL OR p_name IS NULL OR p_mime IS NULL OR p_size IS NULL OR p_size NOT BETWEEN 1 AND 10485760 THEN RETURN jsonb_build_object('state','denied');END IF;
 IF split_part(p_path,'/',1)<>p_owner::text OR split_part(p_path,'/',2)<>'multi' OR split_part(p_path,'/',3)<>p_chat::text OR p_path!~'^[0-9a-f-]{36}/multi/[0-9a-f-]{36}/[0-9a-f-]{36}\.(png|jpe?g|webp|pdf|txt|csv|docx|xlsx|pptx)$' THEN RETURN jsonb_build_object('state','denied');END IF;
 SELECT * INTO f FROM ravdic_shared_route_private.native_multi_attachments WHERE user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND round_id=p_round AND path=p_path AND name=p_name AND mime=p_mime AND size=p_size;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','denied');END IF;
 d:=jsonb_build_object('path',p_path,'name',p_name,'mime',p_mime,'size',p_size);
 IF NOT EXISTS(SELECT 1 FROM public.multi_rounds r JOIN public.multi_memory_chats c ON c.id=r.chat_id AND c.user_id=r.user_id JOIN public.multi_memory_branches b ON b.id=r.branch_id AND b.chat_id=r.chat_id AND b.user_id=r.user_id
 JOIN public.multi_memory_messages m ON m.id=f.message_id AND m.round_id=r.id AND m.chat_id=c.id AND m.branch_id=b.id AND m.user_id=c.user_id
 WHERE r.id=p_round AND r.user_id=p_owner AND r.chat_id=p_chat AND r.branch_id=p_branch AND r.status='claimed' AND r.attempt_id=p_attempt AND r.steps->r.step_cursor->>'status'='preparing'
 AND r.plan->'attachments' @> jsonb_build_array(d) AND m.role='user' AND m.attachments @> jsonb_build_array(d)) THEN RETURN jsonb_build_object('state','denied');END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=p_path AND o.archived_at IS NULL AND NOT coalesce(o.is_delete_marker,false) AND o.id=f.object_id AND o.version IS NOT DISTINCT FROM f.object_version AND o.metadata->>'size'=p_size::text AND o.metadata->>'mimetype'=p_mime) THEN RETURN jsonb_build_object('state','denied');END IF;
 RETURN jsonb_build_object('state','ready','sha256',f.sha256);
END $f$;
COMMIT;
