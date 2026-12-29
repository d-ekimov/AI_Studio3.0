-- Default-disabled native Multi research round and search-worker binding.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN native_multi_research_answers_ready boolean NOT NULL DEFAULT false;
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_enabled() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce((SELECT native_multi_research_ready AND native_multi_research_answers_ready FROM ravdic_shared_route_private.control WHERE singleton),false)
$f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_round_admitted(p_owner uuid,p_round uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT ravdic_shared_route_private.native_multi_research_enabled() AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b JOIN public.multi_rounds r ON r.id=b.round_id AND r.user_id=b.user_id AND r.chat_id=b.chat_id AND r.branch_id=b.branch_id JOIN public.research_jobs j ON j.id=b.job_id AND j.native_multi_round_id=b.round_id AND j.user_id=b.user_id AND j.request_id=b.request_id
 WHERE b.user_id=p_owner AND b.round_id=p_round AND r.plan->>'researchMode'=b.mode AND j.status='ready' AND NOT ravdic_shared_route_private.native_multi_cleanup_frozen(b.chat_id))
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_research_enabled(),ravdic_shared_route_private.native_multi_research_round_admitted(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.native_multi_research_enabled(),ravdic_shared_route_private.native_multi_research_round_admitted(uuid,uuid) TO service_role;
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_round_fence() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.plan?'researchMode' AND (current_user<>'postgres' OR current_setting('ravdic.native_multi_research_round',true) IS DISTINCT FROM NEW.id::text OR coalesce(NEW.plan->>'researchMode','') NOT IN('web','deep') OR NOT ravdic_shared_route_private.native_multi_research_enabled()) THEN RAISE EXCEPTION 'native research requires verified round' USING ERRCODE='42501';END IF;
  RETURN NEW;
 END IF;
 IF OLD.plan IS DISTINCT FROM NEW.plan AND (OLD.plan?'researchMode' OR NEW.plan?'researchMode') THEN RAISE EXCEPTION 'native research plan immutable' USING ERRCODE='42501';END IF;
 IF NEW.plan?'researchMode' AND ((OLD.status IS DISTINCT FROM NEW.status AND NEW.status='claimed') OR (NEW.status='claimed' AND NEW.steps->NEW.step_cursor->>'status'='sent' AND OLD.steps->OLD.step_cursor->>'status' IS DISTINCT FROM 'sent')) AND NOT ravdic_shared_route_private.native_multi_research_round_admitted(NEW.user_id,NEW.id) THEN RAISE EXCEPTION 'native research answer not ready' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER native_multi_research_round_fence BEFORE INSERT OR UPDATE ON public.multi_rounds FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_research_round_fence();
CREATE FUNCTION ravdic_shared_route_private.native_multi_message_research_fence() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.research_job_id IS NOT NULL OR NEW.citations<>'[]'::jsonb THEN RAISE EXCEPTION 'native research message requires receipt' USING ERRCODE='42501';END IF;
  RETURN NEW;
 END IF;
 IF NEW.research_job_id IS NOT DISTINCT FROM OLD.research_job_id AND NEW.citations=OLD.citations THEN RETURN NEW;END IF;
 IF OLD.research_job_id IS NULL AND NEW.role='user' AND NEW.citations='[]'::jsonb AND current_setting('ravdic.native_multi_research_round',true)=NEW.round_id::text AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b WHERE b.user_id=NEW.user_id AND b.chat_id=NEW.chat_id AND b.branch_id=NEW.branch_id AND b.round_id=NEW.round_id AND b.job_id=NEW.research_job_id) THEN RETURN NEW;END IF;
 RAISE EXCEPTION 'native research message immutable' USING ERRCODE='42501';
END $f$;
CREATE TRIGGER native_multi_message_research_fence BEFORE INSERT OR UPDATE OF research_job_id,citations ON public.multi_memory_messages FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_message_research_fence();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_research_round_fence(),ravdic_shared_route_private.native_multi_message_research_fence() FROM PUBLIC,anon,authenticated,service_role;
-- Reuse the previously verified file binding; only a scoped service research wrapper may add researchMode.
CREATE OR REPLACE FUNCTION public.multi_041_create_with_attachments_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_batch uuid,p_plan jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_batches%ROWTYPE;models text[];manifest jsonb;actual_plan jsonb;created_id uuid;msg uuid;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF NOT ravdic_shared_route_private.native_multi_upload_enabled() OR p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_batch IS NULL OR jsonb_typeof(p_plan) IS DISTINCT FROM 'object' OR p_plan?'attachments' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_plan) k WHERE k NOT IN('prompt','participants','historyMode','sharePreviousRounds','discussionMode','researchMode')) THEN RAISE EXCEPTION 'native attachment invalid' USING ERRCODE='42501';END IF;
 IF jsonb_typeof(p_plan->'participants') IS DISTINCT FROM 'array' OR jsonb_typeof(p_plan->'prompt') IS DISTINCT FROM 'string' OR length(btrim(p_plan->>'prompt')) NOT BETWEEN 1 AND 12000 OR p_plan->>'prompt'<>btrim(p_plan->>'prompt') OR coalesce(p_plan->>'historyMode','') NOT IN('economy','standard','extended') OR jsonb_typeof(p_plan->'sharePreviousRounds') IS DISTINCT FROM 'boolean' OR p_plan?'discussionMode' AND coalesce(p_plan->>'discussionMode','') NOT IN('sequential','independent') THEN RAISE EXCEPTION 'native attachment invalid' USING ERRCODE='42501';END IF;
 IF p_plan?'researchMode' AND (coalesce(p_plan->>'researchMode','') NOT IN('web','deep') OR current_setting('ravdic.native_multi_research_round',true) IS DISTINCT FROM p_round::text) THEN RAISE EXCEPTION 'native research requires verified round' USING ERRCODE='42501';END IF;
 SELECT array_agg(v->>'modelId' ORDER BY ord) INTO models FROM jsonb_array_elements(p_plan->'participants') WITH ORDINALITY AS j(v,ord);
 IF NOT ravdic_shared_route_private.native_multi_models_valid(models) THEN RAISE EXCEPTION 'native attachment model unavailable' USING ERRCODE='42501';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND round_id=p_round AND batch_id=p_batch FOR UPDATE;
 IF NOT FOUND OR b.model_ids IS DISTINCT FROM models THEN RAISE EXCEPTION 'native attachment batch mismatch' USING ERRCODE='42501';END IF;
 IF b.state='consumed' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('path',i.path,'name',i.name,'mime',i.mime,'size',i.size) ORDER BY i.ordinal),'[]') INTO manifest FROM ravdic_shared_route_private.native_multi_items i WHERE i.user_id=p_owner AND i.batch_id=p_batch;
  IF EXISTS(SELECT 1 FROM public.multi_rounds r WHERE r.id=p_round AND r.user_id=p_owner AND r.chat_id=p_chat AND r.branch_id=p_branch AND r.plan=p_plan||jsonb_build_object('attachments',manifest)) THEN RETURN p_round;END IF;
  RAISE EXCEPTION 'round_conflict';
 END IF;
 IF b.state<>'ready' OR NOT ravdic_shared_route_private.native_multi_upload_scope(p_owner,p_chat,p_branch,p_round) THEN RAISE EXCEPTION 'native attachment batch not ready' USING ERRCODE='42501';END IF;
 manifest:=ravdic_shared_route_private.native_multi_verified_manifest(p_owner,p_batch);
 IF manifest IS NULL THEN RAISE EXCEPTION 'native attachment receipt changed' USING ERRCODE='42501';END IF;
 actual_plan:=p_plan||jsonb_build_object('attachments',manifest);
 PERFORM set_config('ravdic.native_multi_bound_batch',p_batch::text,true);
 created_id:=public.multi_041_create(p_owner,p_chat,p_branch,p_round,actual_plan);
 IF created_id IS DISTINCT FROM p_round THEN RAISE EXCEPTION 'round_conflict';END IF;
 SELECT m.id INTO STRICT msg FROM public.multi_memory_messages m WHERE m.user_id=p_owner AND m.chat_id=p_chat AND m.branch_id=p_branch AND m.round_id=p_round AND m.role='user' AND m.content=p_plan->>'prompt' AND m.attachments='[]'::jsonb;
 UPDATE public.multi_memory_messages SET attachments=manifest WHERE id=msg AND user_id=p_owner;
 INSERT INTO ravdic_shared_route_private.native_multi_attachments(user_id,chat_id,branch_id,round_id,message_id,path,name,mime,size,sha256,object_id,object_version)
 SELECT p_owner,p_chat,p_branch,p_round,msg,i.path,i.name,i.mime,i.size,i.sha,i.object_id,i.object_version FROM ravdic_shared_route_private.native_multi_items i WHERE i.user_id=p_owner AND i.batch_id=p_batch;
 UPDATE ravdic_shared_route_private.native_multi_batches SET state='consumed' WHERE user_id=p_owner AND batch_id=p_batch AND state='ready';
 IF NOT FOUND THEN RAISE EXCEPTION 'native attachment receipt changed' USING ERRCODE='40001';END IF;
 PERFORM set_config('ravdic.native_multi_bound_batch','',true);
 RETURN created_id;
END $f$;

CREATE FUNCTION public.multi_041_create_research_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_batch uuid,p_plan jsonb,p_query text,p_mode text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE models text[];actual_plan jsonb;q text:=btrim(p_query);r public.multi_rounds%ROWTYPE;b ravdic_shared_route_private.native_multi_research_bindings%ROWTYPE;j public.research_jobs%ROWTYPE;created uuid;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF p_confirmed IS DISTINCT FROM true OR NOT ravdic_shared_route_private.native_multi_research_enabled() THEN RAISE EXCEPTION 'native research unavailable or consent missing' USING ERRCODE='42501';END IF;
 IF p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_mode IS NULL OR p_mode NOT IN('web','deep') OR q IS NULL OR length(q) NOT BETWEEN 1 AND 500 OR jsonb_typeof(p_plan) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_plan) k WHERE k NOT IN('prompt','participants','historyMode','sharePreviousRounds','discussionMode')) THEN RAISE EXCEPTION 'native research invalid' USING ERRCODE='42501';END IF;
 IF jsonb_typeof(p_plan->'participants') IS DISTINCT FROM 'array' OR jsonb_typeof(p_plan->'prompt') IS DISTINCT FROM 'string' OR p_plan->>'prompt' IS DISTINCT FROM q OR coalesce(p_plan->>'historyMode','') NOT IN('economy','standard','extended') OR jsonb_typeof(p_plan->'sharePreviousRounds') IS DISTINCT FROM 'boolean' OR p_plan?'discussionMode' AND coalesce(p_plan->>'discussionMode','') NOT IN('sequential','independent') THEN RAISE EXCEPTION 'native research invalid' USING ERRCODE='42501';END IF;
 SELECT array_agg(v->>'modelId' ORDER BY ord) INTO models FROM jsonb_array_elements(p_plan->'participants') WITH ORDINALITY AS x(v,ord);
 IF NOT ravdic_shared_route_private.native_multi_models_valid(models) THEN RAISE EXCEPTION 'native research model unavailable' USING ERRCODE='42501';END IF;
 actual_plan:=p_plan||jsonb_build_object('researchMode',p_mode);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) THEN RAISE EXCEPTION 'native research chat deleting' USING ERRCODE='42501';END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_research_bindings WHERE round_id=p_round FOR UPDATE;
 IF FOUND THEN
  IF b.user_id IS DISTINCT FROM p_owner OR b.chat_id IS DISTINCT FROM p_chat OR b.branch_id IS DISTINCT FROM p_branch OR b.request_id IS DISTINCT FROM p_round OR b.mode IS DISTINCT FROM p_mode OR b.query_digest IS DISTINCT FROM sha256(convert_to(q,'UTF8')) OR b.job_id IS NULL THEN RAISE EXCEPTION 'round_conflict';END IF;
  SELECT * INTO r FROM public.multi_rounds WHERE id=p_round AND user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
  IF NOT FOUND OR r.plan-'attachments' IS DISTINCT FROM actual_plan OR (p_batch IS NULL AND r.plan?'attachments') OR (p_batch IS NOT NULL AND (NOT(r.plan?'attachments') OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches x WHERE x.user_id=p_owner AND x.chat_id=p_chat AND x.branch_id=p_branch AND x.round_id=p_round AND x.batch_id=p_batch AND x.state='consumed'))) THEN RAISE EXCEPTION 'round_conflict';END IF;
  SELECT * INTO j FROM public.research_jobs WHERE id=b.job_id AND native_multi_round_id=p_round AND user_id=p_owner AND request_id=p_round AND query=q AND mode=p_mode;
  IF NOT FOUND THEN RAISE EXCEPTION 'round_conflict';END IF;RETURN jsonb_build_object('roundId',p_round,'researchId',j.id,'researchStatus',j.status);
 END IF;
 IF EXISTS(SELECT 1 FROM public.multi_rounds WHERE id=p_round) THEN RAISE EXCEPTION 'round_conflict';END IF;
 PERFORM set_config('ravdic.native_multi_research_round',p_round::text,true);
 IF p_batch IS NULL THEN created:=public.multi_041_create(p_owner,p_chat,p_branch,p_round,actual_plan);
 ELSE created:=public.multi_041_create_with_attachments_v2(p_owner,p_session,p_aal,p_chat,p_branch,p_round,p_batch,actual_plan);END IF;
 IF created IS DISTINCT FROM p_round THEN RAISE EXCEPTION 'round_conflict';END IF;
 INSERT INTO ravdic_shared_route_private.native_multi_research_bindings(user_id,chat_id,branch_id,round_id,request_id,query_digest,mode) VALUES(p_owner,p_chat,p_branch,p_round,p_round,sha256(convert_to(q,'UTF8')),p_mode);
 j:=public.research_create(p_owner,p_round,'native_multi',p_round,q,p_mode);
 IF NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings x WHERE x.round_id=p_round AND x.user_id=p_owner AND x.job_id=j.id) THEN RAISE EXCEPTION 'Native research binding changed';END IF;
 UPDATE public.multi_memory_messages SET research_job_id=j.id WHERE user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND round_id=p_round AND role='user' AND content=q AND research_job_id IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'native research message missing';END IF;
 PERFORM set_config('ravdic.native_multi_research_round','',true);
 RETURN jsonb_build_object('roundId',p_round,'researchId',j.id,'researchStatus',j.status);
END $f$;
CREATE FUNCTION public.multi_041_research_status_v2(p_owner uuid,p_session uuid,p_aal text,p_round uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j public.research_jobs%ROWTYPE;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT x.* INTO j FROM ravdic_shared_route_private.native_multi_research_bindings b JOIN public.research_jobs x ON x.id=b.job_id AND x.native_multi_round_id=b.round_id AND x.user_id=b.user_id WHERE b.user_id=p_owner AND b.round_id=p_round;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 RETURN jsonb_build_object('researchId',j.id,'researchStatus',j.status,'researchMode',j.mode);
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_create_research_v2(uuid,uuid,text,uuid,uuid,uuid,uuid,jsonb,text,text,boolean),public.multi_041_research_status_v2(uuid,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_create_research_v2(uuid,uuid,text,uuid,uuid,uuid,uuid,jsonb,text,text,boolean),public.multi_041_research_status_v2(uuid,uuid,text,uuid) TO service_role;
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_worker_allowed(p_job uuid,p_owner uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT ravdic_shared_route_private.native_multi_research_enabled() AND EXISTS(SELECT 1 FROM public.research_jobs j JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=j.id AND b.round_id=j.native_multi_round_id AND b.user_id=j.user_id AND b.request_id=j.request_id JOIN public.multi_rounds r ON r.id=b.round_id AND r.user_id=b.user_id AND r.chat_id=b.chat_id AND r.branch_id=b.branch_id
 WHERE j.id=p_job AND j.user_id=p_owner AND r.status='ready' AND r.plan->>'researchMode'=b.mode AND NOT ravdic_shared_route_private.native_multi_cleanup_frozen(b.chat_id))
$f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.research_schedulable(p_job uuid,p_owner uuid,p_chat uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM public.research_jobs WHERE id=p_job AND native_multi_round_id IS NOT NULL) THEN RETURN ravdic_shared_route_private.native_multi_research_worker_allowed(p_job,p_owner);END IF;
 IF p_chat IS NULL OR NOT ravdic_shared_route_private.is_sealed(p_owner) THEN RETURN true;END IF;
 RETURN EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings b JOIN ravdic_shared_route_private.turns t ON t.user_id=b.user_id AND t.request_id=b.turn_request JOIN ravdic_shared_route_private.heads h ON h.user_id=b.user_id AND h.chat_id=b.chat_id WHERE b.job_id=p_job AND b.user_id=p_owner AND b.chat_id=p_chat AND t.state='research_pending' AND h.state='active');
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_research_worker_allowed(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
-- Native job identity and receipts cannot be manufactured by generic old research endpoints.
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_job_fence() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.native_multi_round_id IS NULL THEN RETURN NEW;END IF;
  IF NOT ravdic_shared_route_private.native_multi_research_enabled() OR NOT ravdic_shared_route_private.native_multi_research_intent(NEW.user_id,NEW.native_multi_round_id,NEW.request_id,NEW.query,NEW.mode) THEN RAISE EXCEPTION 'native research job unbound' USING ERRCODE='42501';END IF;
  RETURN NEW;
 END IF;
 IF TG_OP='DELETE' THEN
  IF OLD.native_multi_round_id IS NOT NULL THEN RAISE EXCEPTION 'native research cleanup required' USING ERRCODE='42501';END IF;
  RETURN OLD;
 END IF;
 IF OLD.native_multi_round_id IS NULL AND NEW.native_multi_round_id IS NULL THEN RETURN NEW;END IF;
 IF NEW.native_multi_round_id IS DISTINCT FROM OLD.native_multi_round_id OR NEW.id IS DISTINCT FROM OLD.id OR NEW.user_id IS DISTINCT FROM OLD.user_id OR NEW.request_id IS DISTINCT FROM OLD.request_id OR NEW.query IS DISTINCT FROM OLD.query OR NEW.mode IS DISTINCT FROM OLD.mode OR NEW.chat_id IS DISTINCT FROM OLD.chat_id OR NEW.multi_chat_id IS DISTINCT FROM OLD.multi_chat_id OR NEW.budget IS DISTINCT FROM OLD.budget THEN RAISE EXCEPTION 'native research identity immutable' USING ERRCODE='42501';END IF;
 IF OLD.status IS DISTINCT FROM NEW.status AND NEW.status='cancelled' THEN RAISE EXCEPTION 'native research cancellation requires explicit route' USING ERRCODE='42501';END IF;
 IF OLD.status IS DISTINCT FROM NEW.status AND NEW.status='running' AND NOT ravdic_shared_route_private.native_multi_research_worker_allowed(OLD.id,OLD.user_id) THEN RAISE EXCEPTION 'native research worker denied' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER native_multi_research_job_fence BEFORE INSERT OR UPDATE OR DELETE ON public.research_jobs FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_research_job_fence();
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_call_fence() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j public.research_jobs%ROWTYPE;BEGIN
 IF TG_OP='INSERT' THEN
  SELECT * INTO j FROM public.research_jobs WHERE id=NEW.job_id AND native_multi_round_id IS NOT NULL;
  IF NOT FOUND THEN RETURN NEW;END IF;
  IF NEW.user_id IS DISTINCT FROM j.user_id OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b WHERE b.round_id=j.native_multi_round_id AND b.job_id=j.id AND b.user_id=j.user_id AND b.request_id=j.request_id) THEN RAISE EXCEPTION 'native research receipt mismatch' USING ERRCODE='42501';END IF;
  IF NEW.step_key='reservation' AND NEW.reserved=j.budget AND NEW.status='succeeded' AND ravdic_shared_route_private.native_multi_research_worker_allowed(j.id,j.user_id) THEN RETURN NEW;END IF;
  IF NEW.status='requested' AND j.status='running' AND j.lease_until>=now() AND ravdic_shared_route_private.native_multi_research_worker_allowed(j.id,j.user_id)
   AND ((NEW.step_key IN('plan','analyse') AND NEW.reserved=0) OR (NEW.step_key~'^search:[0-9]{1,3}$' AND NEW.reserved=CASE WHEN j.mode='deep' THEN 2 ELSE 1 END) OR (NEW.step_key~'^extract:[0-9]{1,3}$' AND NEW.reserved=1)) THEN RETURN NEW;END IF;
  RAISE EXCEPTION 'native research receipt denied' USING ERRCODE='42501';
 END IF;
 SELECT * INTO j FROM public.research_jobs WHERE id=OLD.job_id AND native_multi_round_id IS NOT NULL;
 IF NOT FOUND THEN
  IF TG_OP='UPDATE' AND EXISTS(SELECT 1 FROM public.research_jobs WHERE id=NEW.job_id AND native_multi_round_id IS NOT NULL) THEN RAISE EXCEPTION 'native research receipt immutable' USING ERRCODE='42501';END IF;
  IF TG_OP='DELETE' THEN RETURN OLD;ELSE RETURN NEW;END IF;
 END IF;
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'native research receipt cleanup required' USING ERRCODE='42501';END IF;
 IF NEW.id IS DISTINCT FROM OLD.id OR NEW.job_id IS DISTINCT FROM OLD.job_id OR NEW.user_id IS DISTINCT FROM OLD.user_id OR NEW.step_key IS DISTINCT FROM OLD.step_key OR NEW.reserved IS DISTINCT FROM OLD.reserved OR OLD.status<>'requested' OR NEW.status NOT IN('succeeded','failed','unknown') THEN RAISE EXCEPTION 'native research receipt immutable' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER native_multi_research_call_fence BEFORE INSERT OR UPDATE OR DELETE ON public.research_calls FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_research_call_fence();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_research_job_fence(),ravdic_shared_route_private.native_multi_research_call_fence() FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
