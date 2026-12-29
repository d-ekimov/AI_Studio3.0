-- Draft native rich restore and exact historical attachment proof.
BEGIN;
CREATE FUNCTION public.multi_shared_rich_rows_v2(p_user uuid,p_chat uuid,p_branch uuid)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz,attachments jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at,m.attachments
 FROM public.multi_memory_messages m WHERE m.user_id=p_user AND m.chat_id=p_chat AND m.branch_id=p_branch
 UNION ALL
 SELECT l.id,row_number() OVER(ORDER BY l.created_at,l.id)-1,l.role,ravdic_shared_route_private.multi_legacy_stable(l.model_key),l.content,NULL::uuid,l.speaker,'model'::text,l.created_at,'[]'::jsonb
 FROM public.multi_ai_messages l JOIN ravdic_shared_route_private.multi_bridge b ON b.legacy_chat_id=l.chat_id
 WHERE b.user_id=p_user AND b.legacy_chat_id=p_chat AND b.branch_id=p_branch AND b.state='active'
$f$;
REVOKE ALL ON FUNCTION public.multi_shared_rich_rows_v2(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_shared_rich_rows_v2(uuid,uuid,uuid) TO service_role;
CREATE OR REPLACE FUNCTION public.multi_041_restore(p_user uuid,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz)
 LANGUAGE plpgsql STABLE SET search_path='' AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM public.multi_memory_messages m WHERE m.user_id=p_user AND m.chat_id=p_chat AND m.branch_id=p_branch AND m.attachments<>'[]'::jsonb) THEN RAISE EXCEPTION 'native attachment history requires current client' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at FROM public.multi_shared_rows_v2(p_user,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before) ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
END $f$;
CREATE FUNCTION public.multi_041_restore_rich_v2(p_user uuid,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz,attachments jsonb)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats c JOIN public.multi_memory_branches b ON b.chat_id=c.id AND b.user_id=c.user_id WHERE c.user_id=p_user AND c.id=p_chat AND b.id=p_branch) THEN RETURN;END IF;
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) THEN RAISE EXCEPTION 'native attachment chat deleting' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at,m.attachments FROM public.multi_shared_rich_rows_v2(p_user,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before) ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_restore_rich_v2(uuid,uuid,uuid,bigint,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_restore_rich_v2(uuid,uuid,uuid,bigint,integer) TO service_role;
CREATE FUNCTION public.multi_041_context_attachment_proof_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_attempt uuid,p_origin uuid,p_path text,p_name text,p_mime text,p_size bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.native_multi_attachments%ROWTYPE;d jsonb;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT native_multi_attachments_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.bucket_unversioned() OR ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) OR p_owner IS NULL OR p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_attempt IS NULL OR p_origin IS NULL OR p_path IS NULL OR p_name IS NULL OR p_mime IS NULL OR p_size IS NULL OR p_size NOT BETWEEN 1 AND 10485760 THEN RETURN jsonb_build_object('state','denied');END IF;
 SELECT * INTO f FROM ravdic_shared_route_private.native_multi_attachments WHERE user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND message_id=p_origin AND path=p_path AND name=p_name AND mime=p_mime AND size=p_size;
 IF NOT FOUND OR f.round_id=p_round THEN RETURN jsonb_build_object('state','denied');END IF;
 d:=jsonb_build_object('path',p_path,'name',p_name,'mime',p_mime,'size',p_size);
 IF NOT EXISTS(SELECT 1 FROM public.multi_rounds r JOIN public.multi_memory_messages m ON m.id=f.message_id AND m.round_id=f.round_id AND m.user_id=r.user_id AND m.chat_id=r.chat_id AND m.branch_id=r.branch_id
 WHERE r.id=p_round AND r.user_id=p_owner AND r.chat_id=p_chat AND r.branch_id=p_branch AND r.status='claimed' AND r.attempt_id=p_attempt AND r.steps->r.step_cursor->>'status'='preparing'
 AND coalesce((r.plan->>'sharePreviousRounds')::boolean,false) AND m.role='user' AND m.attachments @> jsonb_build_array(d)
 AND EXISTS(SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(r.previous)='array' THEN r.previous ELSE '[]'::jsonb END) v WHERE v->>'id'=p_origin::text AND v->'attachments' @> jsonb_build_array(d))) THEN RETURN jsonb_build_object('state','denied');END IF;
 IF ravdic_shared_route_private.native_multi_current_object(p_owner,p_chat,p_path,f.object_id,f.object_version)<>'present' OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.id=f.object_id AND o.bucket_id='chat-attachments' AND o.name=p_path AND o.metadata->>'size'=p_size::text AND o.metadata->>'mimetype'=p_mime) THEN RETURN jsonb_build_object('state','denied');END IF;
 RETURN jsonb_build_object('state','ready','sha256',f.sha256);
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_context_attachment_proof_v2(uuid,uuid,text,uuid,uuid,uuid,uuid,uuid,text,text,text,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_context_attachment_proof_v2(uuid,uuid,text,uuid,uuid,uuid,uuid,uuid,text,text,text,bigint) TO service_role;
CREATE FUNCTION ravdic_shared_route_private.native_multi_previous_immutable() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $f$
BEGIN IF NEW.previous IS DISTINCT FROM OLD.previous OR NEW.user_id IS DISTINCT FROM OLD.user_id OR NEW.chat_id IS DISTINCT FROM OLD.chat_id OR NEW.branch_id IS DISTINCT FROM OLD.branch_id THEN RAISE EXCEPTION 'native attachment previous context immutable' USING ERRCODE='42501';END IF;RETURN NEW;END $f$;
CREATE TRIGGER native_multi_previous_immutable BEFORE UPDATE OF previous,user_id,chat_id,branch_id ON public.multi_rounds FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_previous_immutable();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_previous_immutable() FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
