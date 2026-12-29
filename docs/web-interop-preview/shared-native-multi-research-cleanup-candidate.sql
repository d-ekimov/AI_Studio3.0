-- Native research cleanup and cancellation; private accounting remains.
BEGIN;
ALTER TABLE ravdic_shared_route_private.native_multi_research_bindings ADD COLUMN cancel_requested boolean NOT NULL DEFAULT false;
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_cleanup_check(p_owner uuid,p_chat uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 -- Caller already owns the per-owner and per-chat advisory locks. The job
 -- row serializes this check with the actual worker's begin/finish routines.
 PERFORM j.id FROM public.research_jobs j WHERE j.native_multi_round_id IN(SELECT id FROM public.multi_rounds WHERE chat_id=p_chat) OR j.id IN(SELECT job_id FROM ravdic_shared_route_private.native_multi_research_bindings WHERE chat_id=p_chat) ORDER BY j.id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.multi_rounds r LEFT JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.round_id=r.id LEFT JOIN public.research_jobs j ON j.id=b.job_id WHERE r.chat_id=p_chat AND (r.plan?'researchMode' OR b.round_id IS NOT NULL) AND
  (r.user_id IS DISTINCT FROM p_owner OR b.user_id IS DISTINCT FROM p_owner OR b.chat_id IS DISTINCT FROM p_chat OR b.branch_id IS DISTINCT FROM r.branch_id OR j.id IS NULL OR j.user_id IS DISTINCT FROM p_owner OR j.native_multi_round_id IS DISTINCT FROM r.id OR j.request_id IS DISTINCT FROM b.request_id OR j.mode IS DISTINCT FROM b.mode OR r.plan->>'researchMode' IS DISTINCT FROM b.mode OR j.chat_id IS NOT NULL OR j.multi_chat_id IS NOT NULL OR b.query_digest IS DISTINCT FROM sha256(convert_to(btrim(j.query),'UTF8'))))
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b LEFT JOIN public.multi_rounds r ON r.id=b.round_id WHERE b.chat_id=p_chat AND (b.user_id IS DISTINCT FROM p_owner OR r.id IS NULL OR r.chat_id IS DISTINCT FROM p_chat OR r.user_id IS DISTINCT FROM p_owner))
 OR EXISTS(SELECT 1 FROM public.research_jobs j JOIN public.multi_rounds r ON r.id=j.native_multi_round_id WHERE r.chat_id=p_chat AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b WHERE b.job_id=j.id AND b.round_id=r.id AND b.user_id=p_owner AND b.chat_id=p_chat))
 OR EXISTS(SELECT 1 FROM public.research_calls c JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=c.job_id WHERE b.chat_id=p_chat AND c.user_id IS DISTINCT FROM p_owner)
 OR EXISTS(SELECT 1 FROM public.multi_memory_messages m JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=m.research_job_id WHERE b.chat_id=p_chat AND (m.user_id IS DISTINCT FROM p_owner OR m.chat_id IS DISTINCT FROM p_chat OR m.branch_id IS DISTINCT FROM b.branch_id OR m.round_id IS DISTINCT FROM b.round_id))
 OR EXISTS(SELECT 1 FROM public.multi_memory_messages m WHERE m.chat_id=p_chat AND m.research_job_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b WHERE b.job_id=m.research_job_id AND b.round_id=m.round_id AND b.user_id=p_owner AND b.chat_id=p_chat))
 OR EXISTS(SELECT 1 FROM public.ai_messages m JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=m.research_job_id WHERE b.chat_id=p_chat)
 OR EXISTS(SELECT 1 FROM public.multi_ai_messages m JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=m.research_job_id WHERE b.chat_id=p_chat)
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_answer_attempts a JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=a.job_id OR b.round_id=a.round_id WHERE b.chat_id=p_chat AND (a.job_id IS DISTINCT FROM b.job_id OR a.round_id IS DISTINCT FROM b.round_id OR a.user_id IS DISTINCT FROM p_owner)) THEN RETURN 'reference_conflict';END IF;
 IF EXISTS(SELECT 1 FROM public.research_jobs j JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=j.id WHERE b.chat_id=p_chat AND j.status NOT IN('ready','failed','cancelled'))
 OR EXISTS(SELECT 1 FROM public.research_calls c JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=c.job_id WHERE b.chat_id=p_chat AND c.status NOT IN('succeeded','failed')) THEN RETURN 'research_pending';END IF;
 RETURN 'ready';
END $f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_cleanup_context(p_job uuid,p_owner uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.research_jobs j JOIN public.multi_rounds r ON r.id=j.native_multi_round_id AND r.user_id=j.user_id
 JOIN ravdic_shared_route_private.native_multi_cleanup_tickets t ON t.user_id=r.user_id AND t.chat_id=r.chat_id AND t.kind='chat' AND t.state='deleting'
 WHERE j.id=p_job AND j.user_id=p_owner AND t.ticket::text=current_setting('ravdic.native_multi_deleting_ticket',true)
 AND j.status IN('ready','failed','cancelled'))
$f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_cleanup(p_owner uuid,p_chat uuid,p_ticket uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_research_bindings%ROWTYPE;BEGIN
 IF p_ticket::text IS DISTINCT FROM current_setting('ravdic.native_multi_deleting_ticket',true) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_tickets t WHERE t.user_id=p_owner AND t.chat_id=p_chat AND t.ticket=p_ticket AND t.kind='chat' AND t.state='deleting') OR ravdic_shared_route_private.native_multi_research_cleanup_check(p_owner,p_chat)<>'ready' THEN RAISE EXCEPTION 'native research cleanup scope or receipt conflict' USING ERRCODE='42501';END IF;
 FOR b IN SELECT * FROM ravdic_shared_route_private.native_multi_research_bindings WHERE user_id=p_owner AND chat_id=p_chat ORDER BY round_id FOR UPDATE LOOP
  UPDATE public.multi_memory_messages SET research_job_id=NULL,citations='[]' WHERE user_id=p_owner AND chat_id=p_chat AND round_id=b.round_id AND research_job_id=b.job_id;
  -- Remove raw provider results and references. Keep reservation marker,
  -- actual/reserved credit amounts, terminal status and timestamps.
  WITH changed AS (
   UPDATE public.research_calls SET job_id=NULL,result=NULL,usage=NULL,step_key=CASE WHEN step_key='reservation' THEN 'reservation' ELSE 'deleted-history' END
   WHERE user_id=p_owner AND job_id=b.job_id RETURNING id,user_id
  ) INSERT INTO ravdic_shared_route_private.retired_research_calls(user_id,call_id) SELECT user_id,id FROM changed;
  DELETE FROM ravdic_shared_route_private.native_multi_research_answer_attempts WHERE job_id=b.job_id AND round_id=b.round_id AND user_id=p_owner;
  DELETE FROM ravdic_shared_route_private.native_multi_research_bindings WHERE round_id=b.round_id AND job_id=b.job_id AND user_id=p_owner;
  DELETE FROM public.research_jobs WHERE id=b.job_id AND native_multi_round_id=b.round_id AND user_id=p_owner;
  IF NOT FOUND THEN RAISE EXCEPTION 'native research job delete not confirmed';END IF;
 END LOOP;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_research_cleanup_check(uuid,uuid),ravdic_shared_route_private.native_multi_research_cleanup_context(uuid,uuid),ravdic_shared_route_private.native_multi_research_cleanup(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.multi_041_research_cancel_v2(p_owner uuid,p_session uuid,p_aal text,p_round uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE c uuid;r public.multi_rounds%ROWTYPE;b ravdic_shared_route_private.native_multi_research_bindings%ROWTYPE;j public.research_jobs%ROWTYPE;pending boolean;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 SELECT chat_id INTO c FROM public.multi_rounds WHERE id=p_round AND user_id=p_owner;IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(c::text,41));
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(c) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 SELECT * INTO r FROM public.multi_rounds WHERE id=p_round AND user_id=p_owner AND chat_id=c FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_research_bindings WHERE user_id=p_owner AND round_id=p_round AND chat_id=c AND branch_id=r.branch_id FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO j FROM public.research_jobs WHERE id=b.job_id AND user_id=p_owner AND native_multi_round_id=p_round AND request_id=b.request_id AND mode=b.mode FOR UPDATE;
 IF NOT FOUND OR r.plan->>'researchMode' IS DISTINCT FROM b.mode THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF j.status IN('queued','running','unknown') THEN UPDATE ravdic_shared_route_private.native_multi_research_bindings SET cancel_requested=true WHERE round_id=b.round_id AND user_id=p_owner;END IF;
 pending:=j.status='unknown' OR EXISTS(SELECT 1 FROM public.research_calls WHERE job_id=j.id AND (user_id IS DISTINCT FROM p_owner OR status NOT IN('succeeded','failed')));
 -- Stop the round even when an already-started paid step must settle.
 -- No further worker claim is permitted on a stopped native round.
 SELECT * INTO r FROM public.multi_041_step(p_round,p_owner,'stop',NULL,'{}');
 IF r.id IS NULL THEN RAISE EXCEPTION 'native research round stop not confirmed';END IF;
 IF pending THEN RETURN jsonb_build_object('state','cancellation_pending','researchId',j.id,'researchStatus',j.status,'roundStatus',r.status);END IF;
 IF j.status IN('queued','running') THEN
  PERFORM set_config('ravdic.native_research_cancel_job',j.id::text,true);
  UPDATE public.research_jobs SET status='cancelled',lease_until=NULL,error='Research cancelled by owner',updated_at=clock_timestamp() WHERE id=j.id RETURNING * INTO j;
  PERFORM set_config('ravdic.native_research_cancel_job','',true);
 END IF;
 RETURN jsonb_build_object('state','stopped','researchId',j.id,'researchStatus',j.status,'roundStatus',r.status);
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_research_cancel_v2(uuid,uuid,text,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_research_cancel_v2(uuid,uuid,text,uuid,boolean) TO service_role;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_research_job_fence() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.native_multi_round_id IS NULL THEN RETURN NEW;END IF;
  IF NOT ravdic_shared_route_private.native_multi_research_enabled() OR NOT ravdic_shared_route_private.native_multi_research_intent(NEW.user_id,NEW.native_multi_round_id,NEW.request_id,NEW.query,NEW.mode) THEN RAISE EXCEPTION 'native research job unbound' USING ERRCODE='42501';END IF;
  RETURN NEW;
 END IF;
 IF TG_OP='DELETE' THEN
  IF OLD.native_multi_round_id IS NOT NULL AND NOT ravdic_shared_route_private.native_multi_research_cleanup_context(OLD.id,OLD.user_id) THEN RAISE EXCEPTION 'native research cleanup required' USING ERRCODE='42501';END IF;
  RETURN OLD;
 END IF;
 IF OLD.native_multi_round_id IS NULL AND NEW.native_multi_round_id IS NULL THEN RETURN NEW;END IF;
 IF NEW.native_multi_round_id IS DISTINCT FROM OLD.native_multi_round_id OR NEW.id IS DISTINCT FROM OLD.id OR NEW.user_id IS DISTINCT FROM OLD.user_id OR NEW.request_id IS DISTINCT FROM OLD.request_id OR NEW.query IS DISTINCT FROM OLD.query OR NEW.mode IS DISTINCT FROM OLD.mode OR NEW.chat_id IS DISTINCT FROM OLD.chat_id OR NEW.multi_chat_id IS DISTINCT FROM OLD.multi_chat_id OR NEW.budget IS DISTINCT FROM OLD.budget THEN RAISE EXCEPTION 'native research identity immutable' USING ERRCODE='42501';END IF;
 IF OLD.status='cancelled' OR EXISTS(SELECT 1 FROM public.multi_rounds r WHERE r.id=OLD.native_multi_round_id AND ravdic_shared_route_private.native_multi_cleanup_frozen(r.chat_id)) THEN RAISE EXCEPTION 'native research closed' USING ERRCODE='42501';END IF;
 IF OLD.status IS DISTINCT FROM NEW.status AND NEW.status='cancelled' THEN
  IF OLD.status NOT IN('queued','running') OR current_setting('ravdic.native_research_cancel_job',true) IS DISTINCT FROM OLD.id::text OR NEW.lease_until IS NOT NULL OR (to_jsonb(NEW)-ARRAY['status','lease_until','error','updated_at']) IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['status','lease_until','error','updated_at']) OR EXISTS(SELECT 1 FROM public.research_calls WHERE job_id=OLD.id AND status NOT IN('succeeded','failed')) THEN RAISE EXCEPTION 'native research cancellation requires explicit route' USING ERRCODE='42501';END IF;
 END IF;
 IF OLD.status IS DISTINCT FROM NEW.status AND NEW.status='running' AND NOT ravdic_shared_route_private.native_multi_research_worker_allowed(OLD.id,OLD.user_id) THEN RAISE EXCEPTION 'native research worker denied' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_research_call_fence() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j public.research_jobs%ROWTYPE;BEGIN
 IF TG_OP='INSERT' THEN
  SELECT * INTO j FROM public.research_jobs WHERE id=NEW.job_id AND native_multi_round_id IS NOT NULL FOR UPDATE;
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
 IF NEW.job_id IS NULL AND NEW.result IS NULL AND NEW.usage IS NULL AND NEW.step_key=(CASE WHEN OLD.step_key='reservation' THEN 'reservation' ELSE 'deleted-history' END) AND OLD.status IN('succeeded','failed')
 AND (to_jsonb(NEW)-ARRAY['job_id','result','usage','step_key']) IS NOT DISTINCT FROM (to_jsonb(OLD)-ARRAY['job_id','result','usage','step_key'])
 AND ravdic_shared_route_private.native_multi_research_cleanup_context(OLD.job_id,OLD.user_id) THEN RETURN NEW;END IF;
 IF NEW.id IS DISTINCT FROM OLD.id OR NEW.job_id IS DISTINCT FROM OLD.job_id OR NEW.user_id IS DISTINCT FROM OLD.user_id OR NEW.step_key IS DISTINCT FROM OLD.step_key OR NEW.reserved IS DISTINCT FROM OLD.reserved OR OLD.status<>'requested' OR NEW.status NOT IN('succeeded','failed','unknown') THEN RAISE EXCEPTION 'native research receipt immutable' USING ERRCODE='42501';END IF;
 IF OLD.step_key LIKE 'answer:%' AND NEW.status='succeeded' AND NOT ravdic_shared_route_private.native_multi_grounded_valid(j.id,split_part(OLD.step_key,':',2),NEW.result) THEN RAISE EXCEPTION 'native grounded receipt invalid' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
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
 IF OLD.research_job_id IS NOT NULL AND NEW.research_job_id IS NULL AND NEW.citations='[]'::jsonb AND (to_jsonb(NEW)-ARRAY['research_job_id','citations']) IS NOT DISTINCT FROM (to_jsonb(OLD)-ARRAY['research_job_id','citations']) AND ravdic_shared_route_private.native_multi_research_cleanup_context(OLD.research_job_id,OLD.user_id) THEN RETURN NEW;END IF;
 IF OLD.research_job_id IS NULL AND NEW.role='user' AND NEW.citations='[]'::jsonb AND current_setting('ravdic.native_multi_research_round',true)=NEW.round_id::text AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b WHERE b.user_id=NEW.user_id AND b.chat_id=NEW.chat_id AND b.branch_id=NEW.branch_id AND b.round_id=NEW.round_id AND b.job_id=NEW.research_job_id) THEN RETURN NEW;END IF;
 RAISE EXCEPTION 'native research message immutable' USING ERRCODE='42501';
END $f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_resumable(p_owner uuid,p_round uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b JOIN public.research_jobs j ON j.id=b.job_id AND j.native_multi_round_id=b.round_id AND j.user_id=b.user_id WHERE b.round_id=p_round AND b.user_id=p_owner AND NOT b.cancel_requested AND j.status IN('queued','running','ready') AND NOT EXISTS(SELECT 1 FROM public.research_calls c WHERE c.job_id=j.id AND c.status NOT IN('succeeded','failed')))
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_research_resumable(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.native_multi_research_resumable(uuid,uuid) TO service_role;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_research_round_fence() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.plan?'researchMode' AND (current_user<>'postgres' OR current_setting('ravdic.native_multi_research_round',true) IS DISTINCT FROM NEW.id::text OR coalesce(NEW.plan->>'researchMode','') NOT IN('web','deep') OR NOT ravdic_shared_route_private.native_multi_research_enabled()) THEN RAISE EXCEPTION 'native research requires verified round' USING ERRCODE='42501';END IF;
  RETURN NEW;
 END IF;
 IF OLD.plan IS DISTINCT FROM NEW.plan AND (OLD.plan?'researchMode' OR NEW.plan?'researchMode') THEN RAISE EXCEPTION 'native research plan immutable' USING ERRCODE='42501';END IF;
 IF NEW.plan?'researchMode' AND NEW.status='ready' AND OLD.status='stopped' AND NOT ravdic_shared_route_private.native_multi_research_resumable(OLD.user_id,OLD.id) THEN RAISE EXCEPTION 'native research cannot resume' USING ERRCODE='42501';END IF;
 IF NEW.plan?'researchMode' AND ((OLD.status IS DISTINCT FROM NEW.status AND NEW.status='claimed') OR (NEW.status='claimed' AND NEW.steps->NEW.step_cursor->>'status'='sent' AND OLD.steps->OLD.step_cursor->>'status' IS DISTINCT FROM 'sent')) AND NOT ravdic_shared_route_private.native_multi_research_round_admitted(NEW.user_id,NEW.id) THEN
  IF NOT (OLD.status='settlement_unknown' AND NEW.status='claimed' AND NEW.steps->NEW.step_cursor->>'status'='received' AND ravdic_shared_route_private.native_multi_grounded_receipt(OLD.user_id,OLD.id,OLD.plan->'participants'->OLD.step_cursor->>'modelId',OLD.attempt_id) IS NOT NULL) THEN RAISE EXCEPTION 'native research answer not ready' USING ERRCODE='42501';END IF;
 END IF;
 RETURN NEW;
END $f$;
CREATE OR REPLACE FUNCTION public.multi_041_cleanup_prepare_v2(p_expected uuid,p_chat uuid,p_batch uuid,p_request uuid,p_kind text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;batch_row ravdic_shared_route_private.native_multi_batches%ROWTYPE;t ravdic_shared_route_private.native_multi_cleanup_tickets%ROWTYPE;tk uuid;research_state text;
BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_kind IS NULL OR p_kind NOT IN('chat','batch') OR (p_kind='chat' AND p_batch IS NOT NULL) OR (p_kind='batch' AND p_batch IS NULL) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF NOT ravdic_shared_route_private.bucket_unversioned() THEN RETURN jsonb_build_object('state','bucket_conflict');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 SELECT * INTO t FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=u AND request_id=p_request FOR UPDATE;
 IF FOUND THEN IF t.chat_id=p_chat AND t.kind=p_kind AND t.batch_id IS NOT DISTINCT FROM p_batch THEN RETURN jsonb_build_object('state',t.state,'ticket',t.ticket);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=u AND chat_id=p_chat AND state='deleting') THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 IF p_kind='chat' THEN
  IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
  PERFORM id FROM public.multi_rounds WHERE user_id=u AND chat_id=p_chat FOR UPDATE;
  research_state:=ravdic_shared_route_private.native_multi_research_cleanup_check(u,p_chat);
  IF research_state<>'ready' THEN RETURN jsonb_build_object('state',research_state);END IF;
  IF EXISTS(SELECT 1 FROM public.multi_rounds r WHERE r.user_id=u AND r.chat_id=p_chat AND (r.status IN('ready','claimed','settlement_unknown') OR EXISTS(SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(r.steps)='array' THEN r.steps ELSE '[]'::jsonb END) v WHERE v->>'status' IN('preparing','sent','received','unknown')))) THEN RETURN jsonb_build_object('state','round_pending');END IF;
 ELSE
  SELECT * INTO batch_row FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=u AND chat_id=p_chat AND batch_id=p_batch FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
  IF batch_row.state='cancelled' THEN RETURN jsonb_build_object('state','deleted');END IF;
  IF batch_row.state NOT IN('prepared','ready') THEN RETURN jsonb_build_object('state','conflict');END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON i.batch_id=b.batch_id AND i.user_id=b.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND (p_kind='chat' OR b.batch_id=p_batch) AND i.state IN('claimed','unknown')) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON i.batch_id=b.batch_id AND i.user_id=b.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND (p_kind='chat' OR b.batch_id=p_batch) AND ((i.state='received' AND ravdic_shared_route_private.native_multi_current_object(u,p_chat,i.path,i.object_id,i.object_version)='conflict') OR (i.state='pending' AND EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path)))) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF p_kind='chat' AND (EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_attachments f WHERE f.user_id=u AND f.chat_id=p_chat AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON b.batch_id=i.batch_id AND b.user_id=i.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND b.round_id=f.round_id AND i.path=f.path AND i.object_id=f.object_id AND i.object_version IS NOT DISTINCT FROM f.object_version AND i.state='received'))
 OR EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND starts_with(o.name,u::text||'/multi/'||p_chat::text||'/') AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON b.batch_id=i.batch_id AND b.user_id=i.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND i.path=o.name AND i.state='received'))) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 tk:=gen_random_uuid();INSERT INTO ravdic_shared_route_private.native_multi_cleanup_tickets VALUES(u,p_chat,p_batch,p_request,tk,p_kind,'deleting');
 INSERT INTO ravdic_shared_route_private.native_multi_cleanup_objects(ticket,path,object_id,object_version)
 SELECT tk,i.path,i.object_id,i.object_version FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON i.batch_id=b.batch_id AND i.user_id=b.user_id WHERE b.user_id=u AND b.chat_id=p_chat AND (p_kind='chat' OR b.batch_id=p_batch) AND i.state='received';
 UPDATE ravdic_shared_route_private.native_multi_batches b SET state='cancelling' WHERE b.user_id=u AND b.chat_id=p_chat AND (p_kind='chat' OR b.batch_id=p_batch) AND b.state IN('prepared','ready','consumed');
 RETURN jsonb_build_object('state','deleting','ticket',tk);
END $f$;
CREATE OR REPLACE FUNCTION public.multi_041_cleanup_plan_v2(p_owner uuid,p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.native_multi_cleanup_tickets%ROWTYPE;paths jsonb;research_state text;BEGIN
 SELECT * INTO t FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=p_owner AND ticket=p_ticket;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='deleted' THEN RETURN jsonb_build_object('state','deleted');END IF;
 IF t.kind='chat' THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(t.chat_id::text,41));
  research_state:=ravdic_shared_route_private.native_multi_research_cleanup_check(p_owner,t.chat_id);
  IF research_state<>'ready' THEN RETURN jsonb_build_object('state',research_state);END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('path',p.path,'state',ravdic_shared_route_private.native_multi_current_object(p_owner,t.chat_id,p.path,p.object_id,p.object_version)) ORDER BY p.path),'[]') INTO paths FROM (SELECT * FROM ravdic_shared_route_private.native_multi_cleanup_objects WHERE ticket=p_ticket AND NOT acknowledged ORDER BY path LIMIT 20) p;
 RETURN jsonb_build_object('state','deleting','chat_id',t.chat_id,'paths',paths);
END $f$;
CREATE OR REPLACE FUNCTION public.multi_041_cleanup_finalize_v2(p_owner uuid,p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.native_multi_cleanup_tickets%ROWTYPE;n integer;research_state text;BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));
 SELECT * INTO t FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=p_owner AND ticket=p_ticket FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='deleted' THEN RETURN jsonb_build_object('state','deleted');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(t.chat_id::text,41));
 IF NOT ravdic_shared_route_private.bucket_unversioned() OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_objects o WHERE o.ticket=p_ticket AND (NOT o.acknowledged OR ravdic_shared_route_private.native_multi_current_object(p_owner,t.chat_id,o.path,o.object_id,o.object_version)<>'absent')) THEN RETURN jsonb_build_object('state','deleting');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i JOIN ravdic_shared_route_private.native_multi_batches b ON b.batch_id=i.batch_id AND b.user_id=i.user_id WHERE b.user_id=p_owner AND b.chat_id=t.chat_id AND (t.kind='chat' OR b.batch_id=t.batch_id) AND (i.state IN('claimed','unknown') OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path) OR i.state='received' AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_objects o WHERE o.ticket=p_ticket AND o.path=i.path AND o.acknowledged))) THEN RETURN jsonb_build_object('state','deleting');END IF;
 IF t.kind='chat' AND EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND starts_with(name,p_owner::text||'/multi/'||t.chat_id::text||'/')) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF t.kind='chat' THEN
  research_state:=ravdic_shared_route_private.native_multi_research_cleanup_check(p_owner,t.chat_id);
  IF research_state<>'ready' THEN RETURN jsonb_build_object('state',research_state);END IF;
  PERFORM set_config('ravdic.native_multi_deleting_ticket',p_ticket::text,true);
  PERFORM ravdic_shared_route_private.native_multi_research_cleanup(p_owner,t.chat_id,p_ticket);
  DELETE FROM ravdic_shared_route_private.native_multi_attachments WHERE user_id=p_owner AND chat_id=t.chat_id;
 END IF;
 DELETE FROM ravdic_shared_route_private.native_multi_items i USING ravdic_shared_route_private.native_multi_batches b WHERE i.batch_id=b.batch_id AND i.user_id=b.user_id AND b.user_id=p_owner AND b.chat_id=t.chat_id AND (t.kind='chat' OR b.batch_id=t.batch_id);
 UPDATE ravdic_shared_route_private.native_multi_batches b SET state='cancelled' WHERE b.user_id=p_owner AND b.chat_id=t.chat_id AND (t.kind='chat' OR b.batch_id=t.batch_id);
 IF t.kind='chat' THEN
  PERFORM set_config('ravdic.native_multi_deleting_ticket',p_ticket::text,true);
  n:=public.multi_041_delete(p_owner,ARRAY[t.chat_id]);IF n<>1 THEN RAISE EXCEPTION 'native chat delete not confirmed';END IF;
  PERFORM set_config('ravdic.native_multi_deleting_ticket','',true);
 END IF;
 DELETE FROM ravdic_shared_route_private.native_multi_cleanup_objects WHERE ticket=p_ticket;
 UPDATE ravdic_shared_route_private.native_multi_cleanup_tickets SET state='deleted' WHERE ticket=p_ticket AND user_id=p_owner;
 RETURN jsonb_build_object('state','deleted');
END $f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_delete_allowed(p_owner uuid,p_chat uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings WHERE user_id=p_owner AND chat_id=p_chat)
 AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND chat_id=p_chat AND state NOT IN('consumed','cancelled'))
 AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_attachments WHERE user_id=p_owner AND chat_id=p_chat)
 AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_tickets WHERE user_id=p_owner AND chat_id=p_chat AND kind='chat' AND (state<>'deleting' OR ticket::text IS DISTINCT FROM current_setting('ravdic.native_multi_deleting_ticket',true)))
$f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_research_worker_allowed(p_job uuid,p_owner uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT ravdic_shared_route_private.native_multi_research_enabled() AND EXISTS(SELECT 1 FROM public.research_jobs j JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=j.id AND b.round_id=j.native_multi_round_id AND b.user_id=j.user_id AND b.request_id=j.request_id JOIN public.multi_rounds r ON r.id=b.round_id AND r.user_id=b.user_id AND r.chat_id=b.chat_id AND r.branch_id=b.branch_id
 WHERE NOT b.cancel_requested AND j.id=p_job AND j.user_id=p_owner AND r.status='ready' AND r.plan->>'researchMode'=b.mode AND NOT ravdic_shared_route_private.native_multi_cleanup_frozen(b.chat_id))
$f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_research_round_admitted(p_owner uuid,p_round uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT ravdic_shared_route_private.native_multi_research_enabled() AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b JOIN public.multi_rounds r ON r.id=b.round_id AND r.user_id=b.user_id AND r.chat_id=b.chat_id AND r.branch_id=b.branch_id JOIN public.research_jobs j ON j.id=b.job_id AND j.native_multi_round_id=b.round_id AND j.user_id=b.user_id AND j.request_id=b.request_id
 WHERE NOT b.cancel_requested AND b.user_id=p_owner AND b.round_id=p_round AND r.plan->>'researchMode'=b.mode AND j.status='ready' AND NOT ravdic_shared_route_private.native_multi_cleanup_frozen(b.chat_id))
$f$;
CREATE OR REPLACE FUNCTION public.multi_041_research_status_v2(p_owner uuid,p_session uuid,p_aal text,p_round uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j public.research_jobs%ROWTYPE;cancelled boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT x.* INTO j FROM ravdic_shared_route_private.native_multi_research_bindings b JOIN public.research_jobs x ON x.id=b.job_id AND x.native_multi_round_id=b.round_id AND x.user_id=b.user_id WHERE b.user_id=p_owner AND b.round_id=p_round;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT cancel_requested INTO cancelled FROM ravdic_shared_route_private.native_multi_research_bindings WHERE user_id=p_owner AND round_id=p_round AND job_id=j.id;
 RETURN jsonb_build_object('researchId',j.id,'researchStatus',j.status,'researchMode',j.mode,'researchCancelRequested',coalesce(cancelled,false));
END $f$;
COMMIT;
