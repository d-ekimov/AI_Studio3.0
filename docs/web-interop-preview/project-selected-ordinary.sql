BEGIN;
CREATE FUNCTION public.ai_shared_project_turn_prepare_v4(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_project uuid,p_workspace_revision bigint,p_selection jsonb,p_confirmed boolean,p_mode text DEFAULT NULL,p_batch uuid DEFAULT NULL,p_response_length text DEFAULT 'long') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;receipt ravdic_shared_route_private.canonical_project_turns%ROWTYPE;t ravdic_shared_route_private.turns%ROWTYPE;r jsonb;s jsonb;q text:=p_text;marker constant text:=E'\n\n[AI_STUDIO_PROJECT_V1]\n';body text;dig bytea;fp bytea;
BEGIN
 u:=ravdic_shared_route_private.canonical_project_owner(p_expected);
 IF NOT ravdic_shared_route_private.canonical_project_selection_enabled() THEN RAISE EXCEPTION 'Selected project context unavailable' USING ERRCODE='42501';END IF;
 IF NOT ravdic_shared_route_private.canonical_project_selection_valid(p_selection) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_mode IS NOT NULL THEN
  IF p_mode NOT IN('web','deep') OR p_model IS NULL OR p_model NOT IN('chatgpt','deepseek','gemini','gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash') THEN RETURN jsonb_build_object('state','invalid');END IF;
  PERFORM ravdic_shared_route_private.assert_project_research_owner(p_expected,p_batch IS NOT NULL);
  q:=btrim(q);
  IF length(q) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('state','invalid');END IF;
 END IF;
 IF p_batch IS NOT NULL THEN PERFORM ravdic_shared_route_private.assert_upload_owner(p_expected);END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_message IS NULL OR p_project IS NULL OR p_revision IS NULL OR p_revision<1 OR p_workspace_revision IS NULL OR p_workspace_revision<0 OR p_model IS NULL OR length(btrim(p_model)) NOT BETWEEN 1 AND 120 OR q IS NULL OR length(btrim(q))=0 OR octet_length(q)>12000 OR position(marker IN q)>0 OR p_response_length IS NULL OR p_response_length NOT IN('short','medium','long') OR (p_mode IS NOT NULL OR p_batch IS NOT NULL) AND p_response_length<>'long' THEN RETURN jsonb_build_object('state','invalid');END IF;
 dig:=sha256(convert_to(jsonb_build_object('chat',p_chat,'request',p_request,'message',p_message,'revision',p_revision,'model',p_model,'text',q,'project',p_project,'workspaceRevision',p_workspace_revision,'selection',p_selection,'mode',p_mode,'batch',p_batch,'responseLength',p_response_length)::text,'UTF8'));
 -- Lock order never reverses: workspace first then ordinary chat.
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO receipt FROM ravdic_shared_route_private.canonical_project_turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN
  IF receipt.operation_digest IS DISTINCT FROM dig THEN RETURN jsonb_build_object('state','request_conflict');END IF;
  SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request AND chat_id=p_chat AND user_message_id=p_message AND prompt_digest=receipt.content_digest;
  IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_messages m JOIN public.ai_chats c ON c.id=m.chat_id WHERE m.id=p_message AND c.id=p_chat AND c.user_id=u AND m.role='user' AND sha256(convert_to(m.content,'UTF8'))=receipt.content_digest) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
  RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);
 END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request) THEN RETURN jsonb_build_object('state','request_conflict');END IF;
 s:=ravdic_shared_route_private.canonical_project_snapshot_selected(u,p_project,p_workspace_revision,p_selection);
 IF s->>'state'<>'ready' THEN RETURN s;END IF;
 body:=q||marker||(s->'snapshot')::text;
 IF octet_length(body)>12000 THEN RETURN jsonb_build_object('state','capacity');END IF;
 fp:=sha256(convert_to(body,'UTF8'));
 IF p_batch IS NULL THEN r:=public.ai_shared_turn_prepare_v2(u,p_chat,p_request,p_message,p_revision,p_model,body,p_response_length);
 ELSE r:=public.ai_shared_turn_prepare_files_v2(u,p_chat,p_request,p_message,p_revision,p_model,body,p_batch);END IF;
 IF r->>'state'<>'prepared' THEN RETURN r;END IF;
 INSERT INTO ravdic_shared_route_private.canonical_project_turns(user_id,request_id,chat_id,message_id,project_id,workspace_revision,operation_digest,content_digest)
 VALUES(u,p_request,p_chat,p_message,p_project,p_workspace_revision,dig,fp);
 INSERT INTO ravdic_shared_route_private.canonical_project_chats(user_id,project_id,chat_id) VALUES(u,p_project,p_chat) ON CONFLICT DO NOTHING;
 IF p_mode IS NOT NULL THEN
  INSERT INTO ravdic_shared_route_private.research_bindings(user_id,chat_id,turn_request,user_message_id,query_digest,mode,project_query_prefix)
   VALUES(u,p_chat,p_request,p_message,sha256(convert_to(q,'UTF8')),p_mode,true);
  UPDATE ravdic_shared_route_private.turns SET state='research_pending',research_mode=p_mode WHERE user_id=u AND request_id=p_request AND state='prepared';
  IF NOT FOUND THEN RAISE EXCEPTION 'Project research state changed' USING ERRCODE='40001';END IF;
  RETURN jsonb_build_object('state','research_pending','revision',(r->>'revision')::bigint,'request',p_request);
 END IF;
 RETURN r;
END $f$;

REVOKE ALL ON FUNCTION public.ai_shared_project_turn_prepare_v4(uuid,uuid,uuid,uuid,bigint,text,text,uuid,bigint,jsonb,boolean,text,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_turn_prepare_v4(uuid,uuid,uuid,uuid,bigint,text,text,uuid,bigint,jsonb,boolean,text,uuid,text) TO authenticated;
COMMIT;
