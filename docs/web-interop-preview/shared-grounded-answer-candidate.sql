-- PRODUCTION-SHAPED DRAFT only. Canonical answer settlement reads exact durable grounded receipt.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN research_answer_ready boolean NOT NULL DEFAULT false;
CREATE FUNCTION ravdic_shared_route_private.research_alias(p_model text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT CASE p_model WHEN 'chatgpt' THEN 'chatgpt' WHEN 'gpt-6-sol' THEN 'chatgpt' WHEN 'deepseek' THEN 'deepseek' WHEN 'deepseek-v4-1-flash' THEN 'deepseek' WHEN 'gemini' THEN 'gemini' WHEN 'gemini-3-7-flash' THEN 'gemini' END
$f$;
CREATE FUNCTION ravdic_shared_route_private.grounded_enabled(p_owner uuid,p_chat uuid,p_request uuid,p_job uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE singleton AND mode='pilot' AND research_ready AND research_answer_ready)
 AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings b JOIN public.research_jobs j ON j.id=b.job_id WHERE b.user_id=p_owner AND b.chat_id=p_chat AND b.turn_request=p_request AND b.job_id=p_job AND j.user_id=p_owner AND j.chat_id=p_chat AND j.status='ready')
$f$;
CREATE FUNCTION ravdic_shared_route_private.bound_worker_call_v2(p_job uuid,p_owner uuid,p_step text,p_insert boolean) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE;b ravdic_shared_route_private.research_bindings%ROWTYPE;alias text;
BEGIN
 IF p_step IS NULL OR p_step NOT LIKE 'answer:%' THEN RETURN ravdic_shared_route_private.bound_worker_call(p_job,p_owner,p_step);END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.research_bindings WHERE job_id=p_job AND user_id=p_owner;
 IF NOT FOUND THEN RETURN false;END IF;
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND request_id=b.turn_request AND research_job_id=p_job;
 IF NOT FOUND THEN RETURN false;END IF;alias:=ravdic_shared_route_private.research_alias(t.model);
 RETURN alias IS NOT NULL AND p_step='answer:'||alias||':'||t.request_id::text AND (CASE WHEN p_insert THEN t.state='claimed' AND ravdic_shared_route_private.grounded_enabled(p_owner,t.chat_id,t.request_id,p_job) ELSE t.state IN('claimed','unknown','reconcile') END);
END $f$;
CREATE FUNCTION ravdic_shared_route_private.exact_grounded_receipt(p_owner uuid,p_chat uuid,p_request uuid,p_job uuid,p_model text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE rec public.research_calls%ROWTYPE;a jsonb;x jsonb;alias text:=ravdic_shared_route_private.research_alias(p_model);
BEGIN
 IF alias IS NULL OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings WHERE user_id=p_owner AND chat_id=p_chat AND turn_request=p_request AND job_id=p_job) THEN RETURN jsonb_build_object('state','conflict');END IF;
 SELECT * INTO rec FROM public.research_calls WHERE job_id=p_job AND user_id=p_owner AND step_key='answer:'||alias||':'||p_request::text;
 IF NOT FOUND OR rec.status<>'succeeded' THEN RETURN jsonb_build_object('state','unknown');END IF;
 a:=rec.result;
 IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR a->>'model' IS DISTINCT FROM alias OR a->>'research_job_id' IS DISTINCT FROM p_job::text OR jsonb_typeof(a->'content') IS DISTINCT FROM 'string' OR length(btrim(a->>'content')) NOT BETWEEN 1 AND 100000 OR length(a->>'content')>100000 OR jsonb_typeof(a->'citations') IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF jsonb_array_length(a->'citations')>60 THEN RETURN jsonb_build_object('state','conflict');END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(a->'citations') LOOP
  IF NOT EXISTS(SELECT 1 FROM public.research_sources rs WHERE rs.job_id=p_job AND rs.id::text=x->>'source_id' AND rs.label=x->>'label' AND rs.url=x->>'url') THEN RETURN jsonb_build_object('state','conflict');END IF;
 END LOOP;
 RETURN jsonb_build_object('state','ready','answer',a);
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.research_alias(text),ravdic_shared_route_private.grounded_enabled(uuid,uuid,uuid,uuid),ravdic_shared_route_private.bound_worker_call_v2(uuid,uuid,text,boolean),ravdic_shared_route_private.exact_grounded_receipt(uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.bound_worker_call_v2(uuid,uuid,text,boolean) TO service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.grounded_enabled(uuid,uuid,uuid,uuid),ravdic_shared_route_private.exact_grounded_receipt(uuid,uuid,uuid,uuid,text) TO ravdic_shared_settler;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.fence_research_call() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF current_user IN('postgres','service_role') THEN
  IF TG_OP='INSERT' AND ravdic_shared_route_private.bound_worker_call_v2(NEW.job_id,NEW.user_id,NEW.step_key,true) THEN RETURN NEW;END IF;
  IF TG_OP='UPDATE' AND OLD.id=NEW.id AND OLD.job_id=NEW.job_id AND OLD.user_id=NEW.user_id AND OLD.step_key=NEW.step_key AND ravdic_shared_route_private.bound_worker_call_v2(NEW.job_id,NEW.user_id,NEW.step_key,false) THEN RETURN NEW;END IF;
 END IF;
 IF current_user<>'ravdic_shared_deleter' THEN
  IF TG_OP<>'INSERT' THEN PERFORM ravdic_shared_route_private.assert_research_call_write(OLD.id,OLD.job_id);END IF;
  IF TG_OP<>'DELETE' THEN PERFORM ravdic_shared_route_private.assert_research_call_write(NEW.id,NEW.job_id);END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $f$;


CREATE OR REPLACE FUNCTION public.ai_shared_turn_claim_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;ctx jsonb;claim uuid;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 PERFORM set_config('ravdic.shared_service_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=p_chat AND request_id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state<>'prepared' THEN RETURN jsonb_build_object('state',t.state);END IF;
 IF t.research_job_id IS NOT NULL AND NOT ravdic_shared_route_private.grounded_enabled(p_owner,p_chat,p_request,t.research_job_id) THEN RETURN jsonb_build_object('state','research_answer_pending');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
 ctx:=ravdic_shared_route_private.context_window(p_owner,p_chat,t.user_message_id);
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM t.prepared_revision OR ctx->>'state' IS DISTINCT FROM 'ready' OR sha256(convert_to((ctx->'messages')::text,'UTF8')) IS DISTINCT FROM t.context_digest THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 claim:=gen_random_uuid();
 UPDATE ravdic_shared_route_private.turns SET state='claimed',claim_id=claim WHERE user_id=p_owner AND request_id=p_request;
 RETURN jsonb_build_object('state','admitted','claim',claim,'model',t.model,'responseLength',t.response_length,'researchId',t.research_job_id,'messages',ctx->'messages');
END $f$;


CREATE OR REPLACE FUNCTION public.ai_shared_turn_settle_v2(p_owner uuid,p_chat uuid,p_request uuid,p_claim uuid,p_outcome text,p_response text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;fp bytea;nr bigint;ts timestamptz;
BEGIN
 IF p_owner IS NULL OR p_claim IS NULL OR p_outcome IS NULL OR p_outcome NOT IN('unknown','answered','not_dispatched') OR (p_outcome IN('unknown','not_dispatched') AND p_response IS NOT NULL) OR (p_outcome='answered' AND (p_response IS NULL OR length(btrim(p_response))=0 OR length(p_response)>100000 OR octet_length(p_response)>400000)) THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM set_config('ravdic.shared_service_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=p_chat AND request_id=p_request AND claim_id=p_claim FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.research_job_id IS NOT NULL AND p_outcome='answered' THEN RETURN jsonb_build_object('state','research_answer_pending');END IF;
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

CREATE FUNCTION public.ai_shared_research_answer_settle_v2(p_owner uuid,p_chat uuid,p_request uuid,p_claim uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;rec jsonb;answer jsonb;fp bytea;nr bigint;ts timestamptz;
BEGIN
 IF p_owner IS NULL OR p_claim IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM set_config('ravdic.shared_service_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=p_chat AND request_id=p_request AND claim_id=p_claim FOR UPDATE;
 IF NOT FOUND OR t.research_job_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='settled' THEN RETURN jsonb_build_object('state','settled','revision',t.settled_revision);END IF;
 IF t.state NOT IN('claimed','unknown','reconcile') THEN RETURN jsonb_build_object('state',t.state);END IF;
 rec:=ravdic_shared_route_private.exact_grounded_receipt(p_owner,p_chat,p_request,t.research_job_id,t.model);
 IF rec->>'state'<>'ready' THEN
  UPDATE ravdic_shared_route_private.turns SET state=CASE WHEN rec->>'state'='unknown' THEN 'unknown' ELSE 'reconcile' END WHERE user_id=p_owner AND request_id=p_request;
  RETURN jsonb_build_object('state',CASE WHEN rec->>'state'='unknown' THEN 'unknown' ELSE 'reconcile' END);
 END IF;
 answer:=rec->'answer';fp:=sha256(convert_to(answer::text,'UTF8'));
 IF t.response_digest IS NOT NULL AND t.response_digest IS DISTINCT FROM fp THEN RETURN jsonb_build_object('state','receipt_conflict');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM t.prepared_revision OR NOT EXISTS(SELECT 1 FROM public.ai_messages WHERE chat_id=p_chat AND id=t.user_message_id AND research_job_id=t.research_job_id) THEN
  UPDATE ravdic_shared_route_private.turns SET state='reconcile',response_digest=fp WHERE user_id=p_owner AND request_id=p_request;RETURN jsonb_build_object('state','reconcile');
 END IF;
 SELECT greatest(clock_timestamp(),coalesce(max(created_at)+interval '1 microsecond',clock_timestamp())) INTO ts FROM public.ai_messages WHERE chat_id=p_chat;nr:=h.revision+1;
 BEGIN
  INSERT INTO public.ai_messages(id,chat_id,role,content,created_at,research_job_id,citations) VALUES(t.assistant_message_id,p_chat,'assistant',answer->>'content',ts,t.research_job_id,answer->'citations');
  UPDATE public.ai_chats SET updated_at=ts WHERE id=p_chat AND user_id=p_owner;
  UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=ts WHERE user_id=p_owner AND chat_id=p_chat;
  UPDATE ravdic_shared_route_private.turns SET state='settled',response_digest=fp,settled_revision=nr,pending_response=NULL WHERE user_id=p_owner AND request_id=p_request;
 EXCEPTION WHEN unique_violation THEN UPDATE ravdic_shared_route_private.turns SET state='reconcile',response_digest=fp WHERE user_id=p_owner AND request_id=p_request;RETURN jsonb_build_object('state','reconcile');END;
 RETURN jsonb_build_object('state','settled','revision',nr);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_research_answer_settle_v2(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_settler;
ALTER FUNCTION public.ai_shared_research_answer_settle_v2(uuid,uuid,uuid,uuid) OWNER TO ravdic_shared_settler;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_settler;
GRANT EXECUTE ON FUNCTION public.ai_shared_research_answer_settle_v2(uuid,uuid,uuid,uuid) TO service_role;
COMMIT;
