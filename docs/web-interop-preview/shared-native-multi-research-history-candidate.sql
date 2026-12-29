-- Additive research history v3; existing clients fail closed rather than omit citations.
BEGIN;
CREATE FUNCTION public.multi_shared_research_rows_v3(p_user uuid,p_chat uuid,p_branch uuid)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz,attachments jsonb,research_job_id uuid,citations jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at,m.attachments,m.research_job_id,m.citations
 FROM public.multi_memory_messages m WHERE m.user_id=p_user AND m.chat_id=p_chat AND m.branch_id=p_branch
 UNION ALL
 SELECT l.id,row_number() OVER(ORDER BY l.created_at,l.id)-1,l.role,ravdic_shared_route_private.multi_legacy_stable(l.model_key),l.content,NULL::uuid,l.speaker,'model'::text,l.created_at,'[]'::jsonb,NULL::uuid,'[]'::jsonb
 FROM public.multi_ai_messages l JOIN ravdic_shared_route_private.multi_bridge b ON b.legacy_chat_id=l.chat_id
 WHERE b.user_id=p_user AND b.legacy_chat_id=p_chat AND b.branch_id=p_branch AND b.state='active'
$f$;
CREATE FUNCTION public.multi_041_research_history_required_v3(p_user uuid,p_chat uuid,p_branch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.multi_memory_messages m WHERE m.user_id=p_user AND m.chat_id=p_chat AND m.branch_id=p_branch AND (m.research_job_id IS NOT NULL OR m.citations<>'[]'::jsonb))
 OR EXISTS(SELECT 1 FROM public.multi_rounds r WHERE r.user_id=p_user AND r.chat_id=p_chat AND r.branch_id=p_branch AND r.plan?'researchMode')
$f$;
CREATE FUNCTION public.multi_041_restore_research_v3(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz,attachments jsonb,research_job_id uuid,citations jsonb)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats c JOIN public.multi_memory_branches b ON b.chat_id=c.id AND b.user_id=c.user_id WHERE c.user_id=p_owner AND c.id=p_chat AND b.id=p_branch) THEN RETURN;END IF;
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) THEN RAISE EXCEPTION 'native attachment chat deleting' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at,m.attachments,m.research_job_id,m.citations FROM public.multi_shared_research_rows_v3(p_owner,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before) ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
END $f$;
CREATE FUNCTION public.multi_041_research_capabilities_v3(p_owner uuid,p_session uuid,p_aal text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 RETURN jsonb_build_object('researchHistoryVersion',1,'nativeResearch',ravdic_shared_route_private.native_multi_research_enabled(),'researchModels',jsonb_build_array('gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash'));
END $f$;
REVOKE ALL ON FUNCTION public.multi_shared_research_rows_v3(uuid,uuid,uuid),public.multi_041_research_history_required_v3(uuid,uuid,uuid),public.multi_041_restore_research_v3(uuid,uuid,text,uuid,uuid,bigint,integer),public.multi_041_research_capabilities_v3(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_shared_research_rows_v3(uuid,uuid,uuid),public.multi_041_research_history_required_v3(uuid,uuid,uuid),public.multi_041_restore_research_v3(uuid,uuid,text,uuid,uuid,bigint,integer),public.multi_041_research_capabilities_v3(uuid,uuid,text) TO service_role;
CREATE OR REPLACE FUNCTION public.multi_041_restore(p_user uuid,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz)
 LANGUAGE plpgsql STABLE SET search_path='' AS $f$
BEGIN
 IF public.multi_041_research_history_required_v3(p_user,p_chat,p_branch) THEN RAISE EXCEPTION 'native research history requires current client' USING ERRCODE='42501';END IF;
 IF EXISTS(SELECT 1 FROM public.multi_memory_messages m WHERE m.user_id=p_user AND m.chat_id=p_chat AND m.branch_id=p_branch AND m.attachments<>'[]'::jsonb) THEN RAISE EXCEPTION 'native attachment history requires current client' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at FROM public.multi_shared_rows_v2(p_user,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before) ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
END $f$;
CREATE OR REPLACE FUNCTION public.multi_041_restore_rich_v2(p_user uuid,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz,attachments jsonb)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF public.multi_041_research_history_required_v3(p_user,p_chat,p_branch) THEN RAISE EXCEPTION 'native research history requires current client' USING ERRCODE='42501';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats c JOIN public.multi_memory_branches b ON b.chat_id=c.id AND b.user_id=c.user_id WHERE c.user_id=p_user AND c.id=p_chat AND b.id=p_branch) THEN RETURN;END IF;
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) THEN RAISE EXCEPTION 'native attachment chat deleting' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at,m.attachments FROM public.multi_shared_rich_rows_v2(p_user,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before) ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
END $f$;
COMMIT;
