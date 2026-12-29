-- Draft only. Project snapshot belongs in model context, never the web search query.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN project_research_ready boolean NOT NULL DEFAULT false;
ALTER TABLE ravdic_shared_route_private.research_bindings ADD COLUMN project_query_prefix boolean NOT NULL DEFAULT false;
CREATE FUNCTION ravdic_shared_route_private.assert_project_research_owner(p_expected uuid,p_has_files boolean) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN
 u:=ravdic_shared_route_private.assert_research_owner(p_expected);
 IF p_has_files AND ravdic_shared_route_private.assert_combined_research_owner(p_expected) IS DISTINCT FROM u THEN RAISE EXCEPTION 'Project research unavailable' USING ERRCODE='42501';END IF;
 SELECT project_research_ready AND research_answer_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RAISE EXCEPTION 'Project research unavailable' USING ERRCODE='42501';END IF;RETURN u;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.assert_project_research_owner(uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_project_research_owner(uuid,boolean) TO ravdic_shared_writer;
CREATE FUNCTION public.ai_shared_project_research_prepare_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_query text,p_project_snapshot text,p_mode text,p_confirmed boolean,p_batch uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;r jsonb;q text:=btrim(p_query);marker constant text:=E'\n\n[AI_STUDIO_PROJECT_V1]\n';full_text text;fp bytea;
BEGIN
 u:=ravdic_shared_route_private.assert_project_research_owner(p_expected,p_batch IS NOT NULL);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_message IS NULL OR p_revision IS NULL OR p_revision<1 OR p_mode IS NULL OR p_mode NOT IN('web','deep') OR q IS NULL OR length(q) NOT BETWEEN 1 AND 500 OR position(marker IN q)>0 OR p_project_snapshot IS NULL OR length(btrim(p_project_snapshot))=0 OR octet_length(p_project_snapshot)>12000 OR p_model IS NULL OR p_model NOT IN('chatgpt','deepseek','gemini','gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash') THEN RETURN jsonb_build_object('state','invalid');END IF;
 full_text:=q||marker||p_project_snapshot;IF octet_length(full_text)>12000 THEN RETURN jsonb_build_object('state','invalid');END IF;
 fp:=sha256(convert_to(full_text,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN
  IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.prompt_digest=fp AND t.research_mode=p_mode AND t.upload_batch_id IS NOT DISTINCT FROM p_batch AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings b WHERE b.user_id=u AND b.chat_id=p_chat AND b.turn_request=p_request AND b.project_query_prefix AND b.query_digest=sha256(convert_to(q,'UTF8'))) THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;
  RETURN jsonb_build_object('state','request_conflict');
 END IF;
 IF p_batch IS NULL THEN r:=public.ai_shared_turn_prepare_v2(u,p_chat,p_request,p_message,p_revision,p_model,full_text,'long');
 ELSE r:=public.ai_shared_turn_prepare_files_v2(u,p_chat,p_request,p_message,p_revision,p_model,full_text,p_batch);END IF;
 IF r->>'state'<>'prepared' THEN RETURN r;END IF;
 INSERT INTO ravdic_shared_route_private.research_bindings(user_id,chat_id,turn_request,user_message_id,query_digest,mode,project_query_prefix) VALUES(u,p_chat,p_request,p_message,sha256(convert_to(q,'UTF8')),p_mode,true);
 UPDATE ravdic_shared_route_private.turns SET state='research_pending',research_mode=p_mode WHERE user_id=u AND request_id=p_request AND upload_batch_id IS NOT DISTINCT FROM p_batch AND state='prepared';
 IF NOT FOUND THEN RAISE EXCEPTION 'Project research state changed' USING ERRCODE='40001';END IF;
 RETURN jsonb_build_object('state','research_pending','revision',(r->>'revision')::bigint,'request',p_request);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_research_prepare_v2(uuid,uuid,uuid,uuid,bigint,text,text,text,text,boolean,uuid) FROM PUBLIC,anon,authenticated,service_role;
ALTER FUNCTION public.ai_shared_project_research_prepare_v2(uuid,uuid,uuid,uuid,bigint,text,text,text,text,boolean,uuid) OWNER TO ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_research_prepare_v2(uuid,uuid,uuid,uuid,bigint,text,text,text,text,boolean,uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.ai_shared_research_start_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.research_bindings%ROWTYPE;j public.research_jobs%ROWTYPE;q text;full_text text;t ravdic_shared_route_private.turns%ROWTYPE;marker constant text:=E'\n\n[AI_STUDIO_PROJECT_V1]\n';ready boolean;
BEGIN PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT research_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;IF NOT ready THEN RETURN jsonb_build_object('state','denied');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO b FROM ravdic_shared_route_private.research_bindings WHERE user_id=p_owner AND chat_id=p_chat AND turn_request=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.job_id IS NOT NULL THEN SELECT * INTO j FROM public.research_jobs WHERE id=b.job_id AND user_id=p_owner AND chat_id=p_chat;IF NOT FOUND THEN RETURN jsonb_build_object('state','conflict');END IF;RETURN jsonb_build_object('state',j.status,'researchId',j.id);END IF;
 SELECT content INTO full_text FROM public.ai_messages WHERE chat_id=p_chat AND id=b.user_message_id AND role='user';
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND request_id=p_request AND chat_id=p_chat AND user_message_id=b.user_message_id AND state='research_pending' AND research_mode=b.mode FOR UPDATE;
 IF NOT FOUND OR full_text IS NULL OR t.prompt_digest IS DISTINCT FROM sha256(convert_to(full_text,'UTF8')) THEN RETURN jsonb_build_object('state','conflict');END IF;
 q:=full_text;
 IF b.project_query_prefix THEN
  IF position(marker IN full_text)<=1 THEN RETURN jsonb_build_object('state','conflict');END IF;
  q:=split_part(full_text,marker,1);
 END IF;
 IF q IS NULL OR length(q) NOT BETWEEN 1 AND 500 OR b.query_digest IS DISTINCT FROM sha256(convert_to(q,'UTF8')) THEN RETURN jsonb_build_object('state','conflict');END IF;
 -- Reuse the shipped research_create reservation, daily/monthly caps and unique request identity.
 j:=public.research_create(p_owner,p_chat,'chat',p_request,q,b.mode);
 IF NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings WHERE user_id=p_owner AND turn_request=p_request AND job_id=j.id) THEN RAISE EXCEPTION 'Research binding changed';END IF;
 RETURN jsonb_build_object('state',j.status,'researchId',j.id);
END $f$;
COMMIT;
