-- Default-disabled native grounded answer receipt extension. One exact attempt per model/job.
BEGIN;
CREATE TABLE ravdic_shared_route_private.native_multi_research_answer_attempts(
 job_id uuid NOT NULL REFERENCES public.research_jobs(id) ON DELETE RESTRICT,user_id uuid NOT NULL REFERENCES auth.users(id),round_id uuid NOT NULL REFERENCES public.multi_rounds(id) ON DELETE RESTRICT,
 attempt_id uuid NOT NULL UNIQUE,model_id text NOT NULL,alias text NOT NULL,step_key text NOT NULL,PRIMARY KEY(job_id,step_key),UNIQUE(round_id,model_id)
);
ALTER TABLE ravdic_shared_route_private.native_multi_research_answer_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.native_multi_research_answer_attempts FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.native_multi_grounded_valid(p_job uuid,p_alias text,a jsonb) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE x jsonb;BEGIN
 IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR a->>'model' IS DISTINCT FROM p_alias OR a->>'research_job_id' IS DISTINCT FROM p_job::text OR jsonb_typeof(a->'content') IS DISTINCT FROM 'string' OR length(btrim(a->>'content')) NOT BETWEEN 1 AND 100000 OR length(a->>'content')>100000 OR jsonb_typeof(a->'citations') IS DISTINCT FROM 'array' THEN RETURN false;END IF;
 IF jsonb_array_length(a->'citations') NOT BETWEEN 1 AND 60 THEN RETURN false;END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(a->'citations') LOOP
  IF jsonb_typeof(x->'quote') IS DISTINCT FROM 'string' OR length(x->>'quote') NOT BETWEEN 15 AND 500 OR NOT EXISTS(SELECT 1 FROM public.research_sources rs WHERE rs.job_id=p_job AND rs.id::text=x->>'source_id' AND rs.label=x->>'label' AND rs.url=x->>'url' AND position(x->>'quote' IN regexp_replace(btrim(replace(rs.content,chr(160),' ')),'[[:space:]]+',' ','g'))>0) THEN RETURN false;END IF;
 END LOOP;RETURN true;
END $f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_answer_authorized(p_job uuid,p_round uuid,p_alias text) RETURNS boolean LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_answer_attempts a JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=a.job_id AND b.round_id=a.round_id AND b.user_id=a.user_id JOIN public.multi_rounds r ON r.id=a.round_id AND r.user_id=a.user_id AND r.chat_id=b.chat_id AND r.branch_id=b.branch_id JOIN public.research_jobs j ON j.id=a.job_id AND j.native_multi_round_id=r.id AND j.user_id=r.user_id
 WHERE a.job_id=p_job AND a.round_id=p_round AND a.alias=p_alias AND a.step_key='answer:'||p_alias||':'||p_round::text AND a.attempt_id::text=current_setting('ravdic.native_research_answer_attempt',true) AND r.attempt_id=a.attempt_id AND r.status='claimed' AND r.steps->r.step_cursor->>'status'='sent' AND r.plan->'participants'->r.step_cursor->>'modelId'=a.model_id AND ravdic_shared_route_private.research_alias(a.model_id)=p_alias AND j.status='ready' AND ravdic_shared_route_private.native_multi_research_round_admitted(r.user_id,r.id))
$f$;
CREATE FUNCTION public.multi_041_research_answer_claim_v2(p_owner uuid,p_session uuid,p_aal text,p_round uuid,p_attempt uuid,p_job uuid,p_model text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_research_bindings%ROWTYPE;r public.multi_rounds%ROWTYPE;a ravdic_shared_route_private.native_multi_research_answer_attempts%ROWTYPE;model_alias text:=ravdic_shared_route_private.research_alias(p_model);k text;receipt jsonb;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF model_alias IS NULL OR p_round IS NULL OR p_attempt IS NULL OR p_job IS NULL OR NOT ravdic_shared_route_private.native_multi_research_round_admitted(p_owner,p_round) THEN RAISE EXCEPTION 'native research answer unavailable' USING ERRCODE='42501';END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_research_bindings WHERE user_id=p_owner AND round_id=p_round AND job_id=p_job;
 IF NOT FOUND THEN RAISE EXCEPTION 'native research answer unavailable' USING ERRCODE='42501';END IF;
 -- Lock current round first, matching native step transition order.
 SELECT * INTO r FROM public.multi_rounds WHERE id=p_round AND user_id=p_owner AND chat_id=b.chat_id AND branch_id=b.branch_id FOR UPDATE;
 IF NOT FOUND OR r.status<>'claimed' OR r.attempt_id IS DISTINCT FROM p_attempt OR r.steps->r.step_cursor->>'status' IS DISTINCT FROM 'sent' OR r.plan->'participants'->r.step_cursor->>'modelId' IS DISTINCT FROM p_model THEN RAISE EXCEPTION 'native research attempt mismatch' USING ERRCODE='42501';END IF;
 k:='answer:'||model_alias||':'||p_round::text;
 SELECT * INTO a FROM ravdic_shared_route_private.native_multi_research_answer_attempts WHERE job_id=p_job AND step_key=k FOR UPDATE;
 IF FOUND THEN
  IF a.user_id IS DISTINCT FROM p_owner OR a.round_id IS DISTINCT FROM p_round OR a.attempt_id IS DISTINCT FROM p_attempt OR a.model_id IS DISTINCT FROM p_model THEN RAISE EXCEPTION 'native research receipt already attempted' USING ERRCODE='42501';END IF;
 ELSE INSERT INTO ravdic_shared_route_private.native_multi_research_answer_attempts VALUES(p_job,p_owner,p_round,p_attempt,p_model,model_alias,k);
 END IF;
 PERFORM set_config('ravdic.native_research_answer_attempt',p_attempt::text,true);
 receipt:=public.research_answer_claim(p_job,p_round,model_alias);
 PERFORM set_config('ravdic.native_research_answer_attempt','',true);
 RETURN receipt;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_grounded_valid(uuid,text,jsonb),ravdic_shared_route_private.native_multi_answer_authorized(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.multi_041_research_answer_claim_v2(uuid,uuid,text,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_research_answer_claim_v2(uuid,uuid,text,uuid,uuid,uuid,text) TO service_role;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_research_call_fence() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j public.research_jobs%ROWTYPE;BEGIN
 IF TG_OP='INSERT' THEN
  SELECT * INTO j FROM public.research_jobs WHERE id=NEW.job_id AND native_multi_round_id IS NOT NULL;
  IF NOT FOUND THEN RETURN NEW;END IF;
  IF NEW.user_id IS DISTINCT FROM j.user_id OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b WHERE b.round_id=j.native_multi_round_id AND b.job_id=j.id AND b.user_id=j.user_id AND b.request_id=j.request_id) THEN RAISE EXCEPTION 'native research receipt mismatch' USING ERRCODE='42501';END IF;
  IF NEW.step_key='reservation' AND NEW.reserved=j.budget AND NEW.status='succeeded' AND ravdic_shared_route_private.native_multi_research_worker_allowed(j.id,j.user_id) THEN RETURN NEW;END IF;
  IF NEW.status='requested' AND j.status='running' AND j.lease_until>=now() AND ravdic_shared_route_private.native_multi_research_worker_allowed(j.id,j.user_id)
   AND ((NEW.step_key IN('plan','analyse') AND NEW.reserved=0) OR (NEW.step_key~'^search:[0-9]{1,3}$' AND NEW.reserved=CASE WHEN j.mode='deep' THEN 2 ELSE 1 END) OR (NEW.step_key~'^extract:[0-9]{1,3}$' AND NEW.reserved=1)) THEN RETURN NEW;END IF;
  IF NEW.status='requested' AND NEW.reserved=0 AND NEW.step_key='answer:'||split_part(NEW.step_key,':',2)||':'||j.native_multi_round_id::text AND ravdic_shared_route_private.native_multi_answer_authorized(j.id,j.native_multi_round_id,split_part(NEW.step_key,':',2)) THEN RETURN NEW;END IF;
  RAISE EXCEPTION 'native research receipt denied' USING ERRCODE='42501';
 END IF;
 SELECT * INTO j FROM public.research_jobs WHERE id=OLD.job_id AND native_multi_round_id IS NOT NULL;
 IF NOT FOUND THEN
  IF TG_OP='UPDATE' AND EXISTS(SELECT 1 FROM public.research_jobs WHERE id=NEW.job_id AND native_multi_round_id IS NOT NULL) THEN RAISE EXCEPTION 'native research receipt immutable' USING ERRCODE='42501';END IF;
  IF TG_OP='DELETE' THEN RETURN OLD;ELSE RETURN NEW;END IF;
 END IF;
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'native research receipt cleanup required' USING ERRCODE='42501';END IF;
 IF NEW.id IS DISTINCT FROM OLD.id OR NEW.job_id IS DISTINCT FROM OLD.job_id OR NEW.user_id IS DISTINCT FROM OLD.user_id OR NEW.step_key IS DISTINCT FROM OLD.step_key OR NEW.reserved IS DISTINCT FROM OLD.reserved OR OLD.status<>'requested' OR NEW.status NOT IN('succeeded','failed','unknown') THEN RAISE EXCEPTION 'native research receipt immutable' USING ERRCODE='42501';END IF;
 IF OLD.step_key LIKE 'answer:%' AND NEW.status='succeeded' AND NOT ravdic_shared_route_private.native_multi_grounded_valid(j.id,split_part(OLD.step_key,':',2),NEW.result) THEN RAISE EXCEPTION 'native grounded receipt invalid' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_grounded_receipt(p_user uuid,p_round uuid,p_model text,p_attempt uuid) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE rec public.research_calls%ROWTYPE;model_alias text:=ravdic_shared_route_private.research_alias(p_model);job uuid;
BEGIN
 IF model_alias IS NULL OR p_attempt IS NULL THEN RETURN NULL;END IF;
 SELECT a.job_id INTO job FROM ravdic_shared_route_private.native_multi_research_answer_attempts a JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=a.job_id AND b.round_id=a.round_id AND b.user_id=a.user_id JOIN public.multi_rounds r ON r.id=a.round_id AND r.user_id=a.user_id AND r.chat_id=b.chat_id AND r.branch_id=b.branch_id
 WHERE a.user_id=p_user AND a.round_id=p_round AND a.model_id=p_model AND a.alias=model_alias AND a.attempt_id=p_attempt AND r.attempt_id=p_attempt AND r.plan->'participants'->r.step_cursor->>'modelId'=p_model AND ((r.status='claimed' AND r.steps->r.step_cursor->>'status' IN('sent','received')) OR (r.status='settlement_unknown' AND r.steps->r.step_cursor->>'status'='unknown'));
 IF NOT FOUND THEN RETURN NULL;END IF;
 SELECT * INTO rec FROM public.research_calls WHERE job_id=job AND user_id=p_user AND step_key='answer:'||model_alias||':'||p_round::text AND status='succeeded';
 IF NOT FOUND OR NOT ravdic_shared_route_private.native_multi_grounded_valid(job,model_alias,rec.result) THEN RETURN NULL;END IF;
 RETURN jsonb_build_object('modelId',p_model,'text',rec.result->>'content','researchId',job,'citations',rec.result->'citations','usage',coalesce(rec.usage->'answer','{}'::jsonb));
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_grounded_receipt(uuid,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.native_multi_grounded_receipt(uuid,uuid,text,uuid) TO service_role;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_message_research_fence() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r public.multi_rounds%ROWTYPE;receipt jsonb;BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.research_job_id IS NOT NULL OR NEW.citations<>'[]'::jsonb THEN
   SELECT * INTO r FROM public.multi_rounds WHERE id=NEW.round_id AND user_id=NEW.user_id AND chat_id=NEW.chat_id AND branch_id=NEW.branch_id;
   IF NOT FOUND OR NEW.role<>'assistant' OR r.steps->r.step_cursor->>'status' IS DISTINCT FROM 'received' OR r.plan->'participants'->r.step_cursor->>'modelId' IS DISTINCT FROM NEW.participant_id THEN RAISE EXCEPTION 'native research message requires receipt' USING ERRCODE='42501';END IF;
   receipt:=ravdic_shared_route_private.native_multi_grounded_receipt(NEW.user_id,NEW.round_id,NEW.participant_id,r.attempt_id);
   IF receipt IS NULL OR receipt->>'text' IS DISTINCT FROM NEW.content OR receipt->>'researchId' IS DISTINCT FROM NEW.research_job_id::text OR receipt->'citations' IS DISTINCT FROM NEW.citations THEN RAISE EXCEPTION 'native research message requires receipt' USING ERRCODE='42501';END IF;
  END IF;
  RETURN NEW;
 END IF;
 IF NEW.research_job_id IS NOT DISTINCT FROM OLD.research_job_id AND NEW.citations=OLD.citations THEN RETURN NEW;END IF;
 IF OLD.research_job_id IS NULL AND NEW.role='user' AND NEW.citations='[]'::jsonb AND current_setting('ravdic.native_multi_research_round',true)=NEW.round_id::text AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b WHERE b.user_id=NEW.user_id AND b.chat_id=NEW.chat_id AND b.branch_id=NEW.branch_id AND b.round_id=NEW.round_id AND b.job_id=NEW.research_job_id) THEN RETURN NEW;END IF;
 RAISE EXCEPTION 'native research message immutable' USING ERRCODE='42501';
END $f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_research_round_fence() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.plan?'researchMode' AND (current_user<>'postgres' OR current_setting('ravdic.native_multi_research_round',true) IS DISTINCT FROM NEW.id::text OR coalesce(NEW.plan->>'researchMode','') NOT IN('web','deep') OR NOT ravdic_shared_route_private.native_multi_research_enabled()) THEN RAISE EXCEPTION 'native research requires verified round' USING ERRCODE='42501';END IF;
  RETURN NEW;
 END IF;
 IF OLD.plan IS DISTINCT FROM NEW.plan AND (OLD.plan?'researchMode' OR NEW.plan?'researchMode') THEN RAISE EXCEPTION 'native research plan immutable' USING ERRCODE='42501';END IF;
 IF NEW.plan?'researchMode' AND ((OLD.status IS DISTINCT FROM NEW.status AND NEW.status='claimed') OR (NEW.status='claimed' AND NEW.steps->NEW.step_cursor->>'status'='sent' AND OLD.steps->OLD.step_cursor->>'status' IS DISTINCT FROM 'sent')) AND NOT ravdic_shared_route_private.native_multi_research_round_admitted(NEW.user_id,NEW.id) THEN
  IF NOT (OLD.status='settlement_unknown' AND NEW.status='claimed' AND NEW.steps->NEW.step_cursor->>'status'='received' AND ravdic_shared_route_private.native_multi_grounded_receipt(OLD.user_id,OLD.id,OLD.plan->'participants'->OLD.step_cursor->>'modelId',OLD.attempt_id) IS NOT NULL) THEN RAISE EXCEPTION 'native research answer not ready' USING ERRCODE='42501';END IF;
 END IF;
 RETURN NEW;
END $f$;
COMMIT;
