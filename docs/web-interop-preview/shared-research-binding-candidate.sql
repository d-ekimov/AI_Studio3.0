-- PRODUCTION-SHAPED DRAFT only. Bind research to an exact canonical user message; no paid answer yet.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN research_ready boolean NOT NULL DEFAULT false;
ALTER TABLE ravdic_shared_route_private.turns ADD COLUMN research_job_id uuid,ADD COLUMN research_mode text;
ALTER TABLE ravdic_shared_route_private.turns DROP CONSTRAINT turns_state_check;
ALTER TABLE ravdic_shared_route_private.turns ADD CHECK(state IN('prepared','claimed','unknown','reconcile','settled','cancelled','research_pending'));
CREATE TABLE ravdic_shared_route_private.research_bindings(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,chat_id uuid NOT NULL,turn_request uuid NOT NULL,user_message_id uuid NOT NULL,
 query_digest bytea NOT NULL,mode text NOT NULL CHECK(mode IN('web','deep')),job_id uuid UNIQUE,
 PRIMARY KEY(user_id,turn_request)
);
ALTER TABLE ravdic_shared_route_private.research_bindings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.research_bindings FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler,ravdic_shared_deleter;
GRANT SELECT,INSERT ON ravdic_shared_route_private.research_bindings TO ravdic_shared_writer;
GRANT SELECT,DELETE ON ravdic_shared_route_private.research_bindings TO ravdic_shared_deleter;
CREATE POLICY shared_research_binding_client ON ravdic_shared_route_private.research_bindings TO ravdic_shared_writer USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY shared_research_binding_delete ON ravdic_shared_route_private.research_bindings TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner());
GRANT UPDATE(research_job_id) ON public.ai_messages TO ravdic_shared_settler;
CREATE FUNCTION ravdic_shared_route_private.assert_research_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT research_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RAISE EXCEPTION 'Shared research unavailable' USING ERRCODE='42501';END IF;RETURN u;END $f$;
CREATE FUNCTION ravdic_shared_route_private.bind_canonical_research_job(p_owner uuid,p_chat uuid,p_request uuid,p_job uuid,p_query text,p_mode text,p_bind boolean) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.research_bindings%ROWTYPE;ready boolean;
BEGIN
 SELECT research_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.is_sealed(p_owner) THEN RETURN false;END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.research_bindings WHERE user_id=p_owner AND chat_id=p_chat AND turn_request=p_request FOR UPDATE;
 IF NOT FOUND OR b.query_digest IS DISTINCT FROM sha256(convert_to(btrim(p_query),'UTF8')) OR b.mode IS DISTINCT FROM p_mode OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND request_id=p_request AND chat_id=p_chat AND state='research_pending') OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat AND state='active') THEN RETURN false;END IF;
 IF b.job_id=p_job THEN RETURN true;END IF;
 IF p_bind IS DISTINCT FROM true OR b.job_id IS NOT NULL OR p_job IS NULL THEN RETURN false;END IF;
 UPDATE ravdic_shared_route_private.research_bindings SET job_id=p_job WHERE user_id=p_owner AND turn_request=p_request;
 RETURN true;
END $f$;
CREATE FUNCTION ravdic_shared_route_private.bound_worker_call(p_job uuid,p_owner uuid,p_step text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.research_bindings%ROWTYPE;
BEGIN
 IF p_job IS NULL OR p_step IS NULL OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.retired_research_calls rc JOIN public.research_calls c ON c.id=rc.call_id WHERE c.job_id=p_job AND c.step_key=p_step) THEN RETURN false;END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.research_bindings WHERE job_id=p_job AND user_id=p_owner;
 IF NOT FOUND OR NOT ravdic_shared_route_private.is_sealed(p_owner) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=b.chat_id AND state='active') OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND request_id=b.turn_request AND state='research_pending') THEN RETURN false;END IF;
 -- Answer receipts are intentionally not admitted until the canonical grounded-answer route is ready.
 RETURN p_step IN('reservation','plan','analyse') OR p_step~'^(search|extract):[0-9]{1,3}$';
END $f$;
CREATE FUNCTION ravdic_shared_route_private.research_schedulable(p_job uuid,p_owner uuid,p_chat uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF p_chat IS NULL OR NOT ravdic_shared_route_private.is_sealed(p_owner) THEN RETURN true;END IF;
 RETURN EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings b JOIN ravdic_shared_route_private.turns t ON t.user_id=b.user_id AND t.request_id=b.turn_request JOIN ravdic_shared_route_private.heads h ON h.user_id=b.user_id AND h.chat_id=b.chat_id WHERE b.job_id=p_job AND b.user_id=p_owner AND b.chat_id=p_chat AND t.state='research_pending' AND h.state='active');
END $f$;
CREATE FUNCTION ravdic_shared_route_private.ready_research_job(p_owner uuid,p_chat uuid,p_request uuid) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT j.id FROM ravdic_shared_route_private.research_bindings b JOIN public.research_jobs j ON j.id=b.job_id WHERE b.user_id=p_owner AND b.chat_id=p_chat AND b.turn_request=p_request AND j.user_id=p_owner AND j.chat_id=p_chat AND j.status='ready'
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.assert_research_owner(uuid),ravdic_shared_route_private.bind_canonical_research_job(uuid,uuid,uuid,uuid,text,text,boolean),ravdic_shared_route_private.bound_worker_call(uuid,uuid,text),ravdic_shared_route_private.research_schedulable(uuid,uuid,uuid),ravdic_shared_route_private.ready_research_job(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_research_owner(uuid) TO ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.bind_canonical_research_job(uuid,uuid,uuid,uuid,text,text,boolean),ravdic_shared_route_private.bound_worker_call(uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.ready_research_job(uuid,uuid,uuid) TO ravdic_shared_settler;

CREATE OR REPLACE FUNCTION ravdic_shared_route_private.fence_legacy_rows() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 -- No new executor receives table access in this draft; no caller-controlled flags.
 IF current_user IN ('ravdic_shared_writer','ravdic_shared_settler','ravdic_shared_deleter') THEN
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
 END IF;
 IF TG_TABLE_SCHEMA<>'public' THEN RAISE EXCEPTION 'Invalid history fence relation'; END IF;
 IF TG_TABLE_NAME IN ('ai_chats','ai_mobile_chat_records') THEN
  IF TG_OP<>'INSERT' THEN PERFORM ravdic_shared_route_private.assert_owner_write(OLD.user_id); END IF;
  IF TG_OP<>'DELETE' THEN PERFORM ravdic_shared_route_private.assert_owner_write(NEW.user_id); END IF;
 ELSIF TG_TABLE_NAME='ai_messages' THEN
  IF TG_OP<>'INSERT' THEN PERFORM ravdic_shared_route_private.assert_chat_write(OLD.chat_id); END IF;
  IF TG_OP<>'DELETE' THEN PERFORM ravdic_shared_route_private.assert_chat_write(NEW.chat_id); END IF;
 ELSIF TG_TABLE_NAME='research_jobs' THEN
  IF current_user IN ('postgres','service_role') THEN
   IF TG_OP='INSERT' AND NEW.chat_id IS NOT NULL AND ravdic_shared_route_private.bind_canonical_research_job(NEW.user_id,NEW.chat_id,NEW.request_id,NEW.id,NEW.query,NEW.mode,true) THEN RETURN NEW;END IF;
   IF TG_OP='UPDATE' AND NEW.chat_id IS NOT NULL AND OLD.id=NEW.id AND OLD.user_id=NEW.user_id AND OLD.chat_id=NEW.chat_id AND OLD.request_id=NEW.request_id AND OLD.query=NEW.query AND OLD.mode=NEW.mode AND ravdic_shared_route_private.bind_canonical_research_job(NEW.user_id,NEW.chat_id,NEW.request_id,NEW.id,NEW.query,NEW.mode,false) THEN RETURN NEW;END IF;
  END IF;
  -- Only ordinary-chat bindings; independent multi-ИИ is not switched here.
  IF TG_OP<>'INSERT' AND OLD.chat_id IS NOT NULL THEN PERFORM ravdic_shared_route_private.assert_owner_write(OLD.user_id); END IF;
  IF TG_OP<>'DELETE' AND NEW.chat_id IS NOT NULL THEN PERFORM ravdic_shared_route_private.assert_owner_write(NEW.user_id); END IF;
 ELSE RAISE EXCEPTION 'Invalid history fence relation';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $f$;


CREATE OR REPLACE FUNCTION ravdic_shared_route_private.fence_research_call() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF current_user IN('postgres','service_role') THEN
  IF TG_OP='INSERT' AND ravdic_shared_route_private.bound_worker_call(NEW.job_id,NEW.user_id,NEW.step_key) THEN RETURN NEW;END IF;
  IF TG_OP='UPDATE' AND OLD.id=NEW.id AND OLD.job_id=NEW.job_id AND OLD.user_id=NEW.user_id AND OLD.step_key=NEW.step_key AND ravdic_shared_route_private.bound_worker_call(NEW.job_id,NEW.user_id,NEW.step_key) THEN RETURN NEW;END IF;
 END IF;
 IF current_user<>'ravdic_shared_deleter' THEN
  IF TG_OP<>'INSERT' THEN PERFORM ravdic_shared_route_private.assert_research_call_write(OLD.id,OLD.job_id);END IF;
  IF TG_OP<>'DELETE' THEN PERFORM ravdic_shared_route_private.assert_research_call_write(NEW.id,NEW.job_id);END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $f$;

create or replace function public.research_claim(p_job uuid default null) returns public.research_jobs
language plpgsql security definer set search_path='' as $$
declare j public.research_jobs;
begin
 select * into j from public.research_jobs where (p_job is null or id=p_job) and status in ('queued','running')
  and (lease_until is null or lease_until<now()) and ravdic_shared_route_private.research_schedulable(id,user_id,chat_id) order by created_at for update skip locked limit 1;
 if not found then return null;end if;
 if exists(select 1 from public.research_calls where job_id=j.id and status='requested')then
  update public.research_jobs set status='unknown',error='Предыдущий платный шаг не завершился. Автоповтор отключён.',lease_until=null,updated_at=now() where id=j.id;
  update public.research_calls set status='unknown' where job_id=j.id and status='requested';return null;
 end if;
 update public.research_jobs set status='running',lease_until=now()+interval '120 seconds',updated_at=now() where id=j.id returning * into j;
 return j;
end $$;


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
 IF t.research_job_id IS NOT NULL THEN RETURN jsonb_build_object('state','research_answer_pending');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
 ctx:=ravdic_shared_route_private.context_window(p_owner,p_chat,t.user_message_id);
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM t.prepared_revision OR ctx->>'state' IS DISTINCT FROM 'ready' OR sha256(convert_to((ctx->'messages')::text,'UTF8')) IS DISTINCT FROM t.context_digest THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 claim:=gen_random_uuid();
 UPDATE ravdic_shared_route_private.turns SET state='claimed',claim_id=claim WHERE user_id=p_owner AND request_id=p_request;
 RETURN jsonb_build_object('state','admitted','claim',claim,'model',t.model,'responseLength',t.response_length,'messages',ctx->'messages');
END $f$;

CREATE OR REPLACE FUNCTION public.ai_shared_turn_status_v2(p_expected uuid,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;j uuid;
BEGIN u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND request_id=p_request;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT job_id INTO j FROM ravdic_shared_route_private.research_bindings WHERE user_id=u AND turn_request=p_request;
 RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'model',t.model,'responseLength',t.response_length,'researchMode',t.research_mode,'researchId',j);
END $f$;

CREATE OR REPLACE FUNCTION public.ai_shared_delete_finalize_v2(p_owner uuid,p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.delete_tickets%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;dep text;nr bigint;
BEGIN
 PERFORM set_config('ravdic.shared_delete_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.delete_tickets WHERE user_id=p_owner AND ticket=p_ticket FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='deleted' THEN RETURN jsonb_build_object('state','deleted','revision',t.revision);END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=t.chat_id FOR UPDATE;
 IF h.state IS DISTINCT FROM 'deleting' OR h.revision IS DISTINCT FROM t.revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.delete_objects WHERE user_id=p_owner AND ticket=p_ticket AND state<>'gone') OR ravdic_shared_route_private.delete_storage_remaining(p_owner,t.chat_id) THEN RETURN jsonb_build_object('state','attachments_remaining');END IF;
 dep:=ravdic_shared_route_private.delete_dependencies(p_owner,t.chat_id);IF dep<>'ready' THEN RETURN jsonb_build_object('state',dep);END IF;
 -- Retain minimal IDs only to prevent replays. Paid research accounting values/status stay, result/usage/query-derived key are erased.
 INSERT INTO ravdic_shared_route_private.retired_requests(user_id,request_id,chat_id)
 SELECT p_owner,request_id,t.chat_id FROM (SELECT request_id FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=t.chat_id UNION SELECT request_id FROM ravdic_shared_route_private.metadata_receipts WHERE user_id=p_owner AND chat_id=t.chat_id UNION SELECT request_id FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND chat_id=t.chat_id) requests ON CONFLICT DO NOTHING;
 INSERT INTO ravdic_shared_route_private.retired_research_calls(user_id,call_id)
 SELECT p_owner,c.id FROM public.research_calls c JOIN public.research_jobs j ON j.id=c.job_id WHERE j.user_id=p_owner AND j.chat_id=t.chat_id AND c.user_id=p_owner ON CONFLICT DO NOTHING;
 UPDATE public.research_calls SET job_id=NULL,result=NULL,usage=NULL,step_key=CASE WHEN step_key='reservation' THEN 'reservation' ELSE 'deleted-history' END WHERE user_id=p_owner AND job_id IN(SELECT id FROM public.research_jobs WHERE user_id=p_owner AND chat_id=t.chat_id);
 DELETE FROM public.ai_messages WHERE chat_id=t.chat_id;
 DELETE FROM public.research_jobs WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM public.ai_chats WHERE user_id=p_owner AND id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.metadata_receipts WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.research_bindings WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.delete_objects WHERE user_id=p_owner AND ticket=p_ticket;
 nr:=t.revision+1;UPDATE ravdic_shared_route_private.heads SET state='deleted',revision=nr,updated_at=clock_timestamp() WHERE user_id=p_owner AND chat_id=t.chat_id;
 UPDATE ravdic_shared_route_private.delete_tickets SET state='deleted',revision=nr WHERE user_id=p_owner AND ticket=p_ticket;
 RETURN jsonb_build_object('state','deleted','revision',nr);
END $f$;


CREATE FUNCTION public.ai_shared_research_prepare_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_query text,p_mode text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;r jsonb;q text:=btrim(p_query);
BEGIN u:=ravdic_shared_route_private.assert_research_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_mode IS NULL OR p_mode NOT IN('web','deep') OR q IS NULL OR length(q) NOT BETWEEN 1 AND 500 OR p_model IS NULL OR p_model NOT IN('chatgpt','deepseek','gemini','gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash') THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.prompt_digest=sha256(convert_to(q,'UTF8')) AND t.research_mode=p_mode THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 r:=public.ai_shared_turn_prepare_v2(u,p_chat,p_request,p_message,p_revision,p_model,q,'long');
 IF r->>'state'<>'prepared' THEN RETURN r;END IF;
 INSERT INTO ravdic_shared_route_private.research_bindings(user_id,chat_id,turn_request,user_message_id,query_digest,mode) VALUES(u,p_chat,p_request,p_message,sha256(convert_to(q,'UTF8')),p_mode);
 UPDATE ravdic_shared_route_private.turns SET state='research_pending',research_mode=p_mode WHERE user_id=u AND request_id=p_request;
 RETURN jsonb_build_object('state','research_pending','revision',(r->>'revision')::bigint,'request',p_request);
END $f$;
CREATE FUNCTION public.ai_shared_research_start_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.research_bindings%ROWTYPE;j public.research_jobs%ROWTYPE;q text;ready boolean;
BEGIN PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT research_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;IF NOT ready THEN RETURN jsonb_build_object('state','denied');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO b FROM ravdic_shared_route_private.research_bindings WHERE user_id=p_owner AND chat_id=p_chat AND turn_request=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.job_id IS NOT NULL THEN SELECT * INTO j FROM public.research_jobs WHERE id=b.job_id AND user_id=p_owner AND chat_id=p_chat;IF NOT FOUND THEN RETURN jsonb_build_object('state','conflict');END IF;RETURN jsonb_build_object('state',j.status,'researchId',j.id);END IF;
 SELECT content INTO q FROM public.ai_messages WHERE chat_id=p_chat AND id=b.user_message_id AND role='user';
 IF q IS NULL OR b.query_digest<>sha256(convert_to(q,'UTF8')) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND request_id=p_request AND state='research_pending') THEN RETURN jsonb_build_object('state','conflict');END IF;
 -- Reuse the shipped research_create reservation, daily/monthly caps and unique request identity.
 j:=public.research_create(p_owner,p_chat,'chat',p_request,q,b.mode);
 IF NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings WHERE user_id=p_owner AND turn_request=p_request AND job_id=j.id) THEN RAISE EXCEPTION 'Research binding changed';END IF;
 RETURN jsonb_build_object('state',j.status,'researchId',j.id);
END $f$;
CREATE FUNCTION public.ai_shared_research_mark_ready_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;j uuid;ctx jsonb;nr bigint;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 PERFORM set_config('ravdic.shared_service_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND request_id=p_request AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state<>'research_pending' THEN RETURN jsonb_build_object('state',t.state,'researchId',t.research_job_id);END IF;
 j:=ravdic_shared_route_private.ready_research_job(p_owner,p_chat,p_request);IF j IS NULL THEN RETURN jsonb_build_object('state','research_pending');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM t.prepared_revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 UPDATE public.ai_messages SET research_job_id=j WHERE id=t.user_message_id AND chat_id=p_chat;
 IF NOT FOUND THEN RAISE EXCEPTION 'Research message missing';END IF;
 ctx:=ravdic_shared_route_private.context_window(p_owner,p_chat,t.user_message_id);IF ctx->>'state'<>'ready' THEN RAISE EXCEPTION 'Research context changed' USING ERRCODE='40001';END IF;
 nr:=h.revision+1;UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=p_owner AND chat_id=p_chat;
 UPDATE ravdic_shared_route_private.turns SET state='prepared',prepared_revision=nr,research_job_id=j,context_digest=sha256(convert_to((ctx->'messages')::text,'UTF8')) WHERE user_id=p_owner AND request_id=p_request;
 RETURN jsonb_build_object('state','research_answer_pending','researchId',j,'revision',nr);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_research_prepare_v2(uuid,uuid,uuid,uuid,bigint,text,text,text,boolean),public.ai_shared_research_start_v2(uuid,uuid,text,uuid,uuid),public.ai_shared_research_mark_ready_v2(uuid,uuid,text,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_writer,ravdic_shared_settler;
ALTER FUNCTION public.ai_shared_research_prepare_v2(uuid,uuid,uuid,uuid,bigint,text,text,text,boolean) OWNER TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_research_mark_ready_v2(uuid,uuid,text,uuid,uuid) OWNER TO ravdic_shared_settler;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_writer,ravdic_shared_settler;
GRANT EXECUTE ON FUNCTION public.ai_shared_research_prepare_v2(uuid,uuid,uuid,uuid,bigint,text,text,text,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_research_start_v2(uuid,uuid,text,uuid,uuid),public.ai_shared_research_mark_ready_v2(uuid,uuid,text,uuid,uuid) TO service_role;
COMMIT;
