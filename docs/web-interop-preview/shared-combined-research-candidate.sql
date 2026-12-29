-- Draft, apply only after explicit approval and verified migration prerequisites.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN combined_research_ready boolean NOT NULL DEFAULT false;
CREATE FUNCTION ravdic_shared_route_private.assert_combined_research_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid; ready boolean;
BEGIN
 u:=ravdic_shared_route_private.assert_research_owner(p_expected);
 IF ravdic_shared_route_private.assert_upload_owner(p_expected) IS DISTINCT FROM u THEN RAISE EXCEPTION 'Combined research unavailable' USING ERRCODE='42501';END IF;
 SELECT combined_research_ready AND research_answer_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RAISE EXCEPTION 'Combined research unavailable' USING ERRCODE='42501'; END IF;
 RETURN u;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.assert_combined_research_owner(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_combined_research_owner(uuid) TO ravdic_shared_writer;
-- Exact replay identity also binds the operation class: text vs files vs research vs combined.
CREATE OR REPLACE FUNCTION public.ai_shared_turn_prepare_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_response_length text DEFAULT 'long') RETURNS jsonb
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
  IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.response_length=p_response_length AND t.prompt_digest=fp AND t.upload_batch_id IS NULL AND t.research_mode IS NULL THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;
  RETURN jsonb_build_object('state','request_conflict');
 END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending','revision',h.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_batches WHERE user_id=u AND chat_id=p_chat AND state NOT IN('consumed','cancelled')) THEN RETURN jsonb_build_object('state','upload_pending','revision',h.revision);END IF;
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
CREATE OR REPLACE FUNCTION public.ai_shared_turn_prepare_files_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;t ravdic_shared_route_private.turns%ROWTYPE;b ravdic_shared_route_private.upload_batches%ROWTYPE;ctx jsonb;files jsonb;fp bytea;ts timestamptz;nr bigint;
BEGIN
 u:=ravdic_shared_route_private.assert_upload_owner(p_expected);
 IF p_chat IS NULL OR p_request IS NULL OR p_message IS NULL OR p_batch IS NULL OR p_revision IS NULL OR p_revision<1 OR p_model IS NULL OR length(btrim(p_model)) NOT BETWEEN 1 AND 120 OR length(p_model)>120 OR p_text IS NULL OR octet_length(p_text) NOT BETWEEN 1 AND 12000 OR length(btrim(p_text))=0 THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));h:=ravdic_shared_route_private.ensure_head(u,p_chat);
 IF h.chat_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF h.state<>'active' THEN RETURN jsonb_build_object('state',h.state);END IF;
 fp:=sha256(convert_to(p_text,'UTF8'));SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.prompt_digest=fp AND t.upload_batch_id=p_batch AND t.research_mode IS NULL THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending');END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=u AND chat_id=p_chat AND batch_id=p_batch FOR UPDATE;
 IF NOT FOUND OR b.state<>'ready' OR b.revision<>p_revision THEN RETURN jsonb_build_object('state','upload_pending');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE user_id=u AND batch_id=p_batch AND NOT ravdic_shared_route_private.upload_object_matches(u,p_batch,item_id)) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 SELECT jsonb_agg(jsonb_build_object('path',path,'name',name,'mime',mime,'size',size) ORDER BY ordinal) INTO files FROM ravdic_shared_route_private.upload_items WHERE user_id=u AND batch_id=p_batch;
 IF files IS NULL OR jsonb_array_length(files) NOT BETWEEN 1 AND 4 THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 SELECT greatest(clock_timestamp(),coalesce(max(created_at)+interval '1 microsecond',clock_timestamp())) INTO ts FROM public.ai_messages WHERE chat_id=p_chat;nr:=h.revision+1;
 BEGIN
  INSERT INTO public.ai_messages(id,chat_id,role,content,created_at,attachments) VALUES(p_message,p_chat,'user',p_text,ts,files);
  ctx:=ravdic_shared_route_private.context_window(u,p_chat,p_message);IF ctx->>'state'<>'ready' THEN RAISE EXCEPTION 'unsupported' USING ERRCODE='P0002';END IF;
  UPDATE public.ai_chats SET model=p_model,updated_at=ts WHERE id=p_chat AND user_id=u;
  UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=ts WHERE user_id=u AND chat_id=p_chat;
  INSERT INTO ravdic_shared_route_private.turns(user_id,request_id,chat_id,user_message_id,assistant_message_id,model,response_length,base_revision,prepared_revision,prompt_digest,context_digest,state,upload_batch_id) VALUES(u,p_request,p_chat,p_message,gen_random_uuid(),p_model,'long',p_revision,nr,fp,sha256(convert_to((ctx->'messages')::text,'UTF8')),'prepared',p_batch);
  UPDATE ravdic_shared_route_private.upload_batches SET state='consumed' WHERE user_id=u AND batch_id=p_batch;
 EXCEPTION WHEN no_data_found THEN RETURN jsonb_build_object('state','unsupported_context');WHEN unique_violation THEN RETURN jsonb_build_object('state','conflict');END;
 RETURN jsonb_build_object('state','prepared','revision',nr,'request',p_request);
END $f$;
CREATE OR REPLACE FUNCTION public.ai_shared_research_prepare_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_query text,p_mode text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;r jsonb;q text:=btrim(p_query);
BEGIN u:=ravdic_shared_route_private.assert_research_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_mode IS NULL OR p_mode NOT IN('web','deep') OR q IS NULL OR length(q) NOT BETWEEN 1 AND 500 OR p_model IS NULL OR p_model NOT IN('chatgpt','deepseek','gemini','gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash') THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.prompt_digest=sha256(convert_to(q,'UTF8')) AND t.research_mode=p_mode AND t.upload_batch_id IS NULL THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 r:=public.ai_shared_turn_prepare_v2(u,p_chat,p_request,p_message,p_revision,p_model,q,'long');
 IF r->>'state'<>'prepared' THEN RETURN r;END IF;
 INSERT INTO ravdic_shared_route_private.research_bindings(user_id,chat_id,turn_request,user_message_id,query_digest,mode) VALUES(u,p_chat,p_request,p_message,sha256(convert_to(q,'UTF8')),p_mode);
 UPDATE ravdic_shared_route_private.turns SET state='research_pending',research_mode=p_mode WHERE user_id=u AND request_id=p_request;
 RETURN jsonb_build_object('state','research_pending','revision',(r->>'revision')::bigint,'request',p_request);
END $f$;
CREATE FUNCTION public.ai_shared_research_prepare_files_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_query text,p_mode text,p_confirmed boolean,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;r jsonb;q text:=btrim(p_query);fp bytea;
BEGIN
 u:=ravdic_shared_route_private.assert_combined_research_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_message IS NULL OR p_batch IS NULL OR p_revision IS NULL OR p_revision<1 OR p_mode IS NULL OR p_mode NOT IN('web','deep') OR q IS NULL OR length(q) NOT BETWEEN 1 AND 500 OR p_model IS NULL OR p_model NOT IN('chatgpt','deepseek','gemini','gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash') THEN RETURN jsonb_build_object('state','invalid');END IF;
 fp:=sha256(convert_to(q,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN
  IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.prompt_digest=fp AND t.research_mode=p_mode AND t.upload_batch_id=p_batch THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;
  RETURN jsonb_build_object('state','request_conflict');
 END IF;
 -- The verified batch and immutable message are consumed exactly once, in this transaction;
 -- no service can see the temporary 'prepared' state before research_pending commits.
 r:=public.ai_shared_turn_prepare_files_v2(u,p_chat,p_request,p_message,p_revision,p_model,q,p_batch);
 IF r->>'state'<>'prepared' THEN RETURN r;END IF;
 INSERT INTO ravdic_shared_route_private.research_bindings(user_id,chat_id,turn_request,user_message_id,query_digest,mode) VALUES(u,p_chat,p_request,p_message,fp,p_mode);
 UPDATE ravdic_shared_route_private.turns SET state='research_pending',research_mode=p_mode WHERE user_id=u AND request_id=p_request AND upload_batch_id=p_batch AND state='prepared';
 IF NOT FOUND THEN RAISE EXCEPTION 'Combined research state changed' USING ERRCODE='40001';END IF;
 RETURN jsonb_build_object('state','research_pending','revision',(r->>'revision')::bigint,'request',p_request);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_research_prepare_files_v2(uuid,uuid,uuid,uuid,bigint,text,text,text,boolean,uuid) FROM PUBLIC,anon,authenticated,service_role;
ALTER FUNCTION public.ai_shared_research_prepare_files_v2(uuid,uuid,uuid,uuid,bigint,text,text,text,boolean,uuid) OWNER TO ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION public.ai_shared_research_prepare_files_v2(uuid,uuid,uuid,uuid,bigint,text,text,text,boolean,uuid) TO authenticated;
COMMIT;
