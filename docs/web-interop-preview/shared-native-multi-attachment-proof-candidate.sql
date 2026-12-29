-- Default-disabled native Multi attachment proof only. No upload or activation.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN native_multi_attachments_ready boolean NOT NULL DEFAULT false;
ALTER TABLE public.multi_memory_messages ADD COLUMN attachments jsonb NOT NULL DEFAULT '[]'::jsonb;
ALTER TABLE public.multi_memory_messages ADD CONSTRAINT native_multi_attachment_shape CHECK(jsonb_typeof(attachments)='array' AND jsonb_array_length(attachments)<=4 AND (role='user' OR attachments='[]'::jsonb));
CREATE TABLE ravdic_shared_route_private.native_multi_attachments(
 user_id uuid NOT NULL REFERENCES auth.users(id),chat_id uuid NOT NULL,branch_id uuid NOT NULL,round_id uuid NOT NULL REFERENCES public.multi_rounds(id) ON DELETE RESTRICT,
 message_id uuid NOT NULL REFERENCES public.multi_memory_messages(id) ON DELETE RESTRICT,
 path text PRIMARY KEY,name text NOT NULL,mime text NOT NULL,size bigint NOT NULL CHECK(size BETWEEN 1 AND 10485760),
 sha256 text NOT NULL CHECK(sha256~'^[0-9a-f]{64}$'),object_id uuid NOT NULL,object_version text
);
ALTER TABLE ravdic_shared_route_private.native_multi_attachments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.native_multi_attachments FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.multi_041_attachment_proof_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_attempt uuid,p_path text,p_name text,p_mime text,p_size bigint) RETURNS jsonb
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
 IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=p_path AND o.id=f.object_id AND o.version IS NOT DISTINCT FROM f.object_version AND o.metadata->>'size'=p_size::text AND o.metadata->>'mimetype'=p_mime) THEN RETURN jsonb_build_object('state','denied');END IF;
 RETURN jsonb_build_object('state','ready','sha256',f.sha256);
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_attachment_proof_v2(uuid,uuid,text,uuid,uuid,uuid,uuid,text,text,text,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_attachment_proof_v2(uuid,uuid,text,uuid,uuid,uuid,uuid,text,text,text,bigint) TO service_role;
COMMIT;
