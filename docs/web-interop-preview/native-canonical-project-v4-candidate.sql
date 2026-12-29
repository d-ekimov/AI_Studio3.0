-- Native Multi project context. Default-disabled, service-only create/restore.
-- Project bytes are derived from canonical owner rows and never added to search query.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN native_project_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_shared_route_private.native_project_intents(
 round_id uuid PRIMARY KEY,user_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,
 context_digest bytea NOT NULL CHECK(octet_length(context_digest)=32)
);
CREATE TABLE ravdic_shared_route_private.native_project_bindings(
 round_id uuid PRIMARY KEY REFERENCES public.multi_rounds(id) ON DELETE CASCADE,
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,chat_id uuid NOT NULL,branch_id uuid NOT NULL,
 message_id uuid NOT NULL UNIQUE REFERENCES public.multi_memory_messages(id) ON DELETE CASCADE,
 project_id uuid NOT NULL,workspace_revision bigint NOT NULL CHECK(workspace_revision>=0),
 request_digest bytea NOT NULL CHECK(octet_length(request_digest)=32),context_digest bytea NOT NULL CHECK(octet_length(context_digest)=32)
);
CREATE TABLE ravdic_shared_route_private.native_project_links(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 project_id uuid NOT NULL REFERENCES public.ai_projects(id) ON DELETE CASCADE,
 chat_id uuid NOT NULL,branch_id uuid NOT NULL,
 PRIMARY KEY(user_id,project_id,chat_id,branch_id),
 FOREIGN KEY(branch_id,chat_id,user_id) REFERENCES public.multi_memory_branches(id,chat_id,user_id) ON DELETE CASCADE
);
ALTER TABLE ravdic_shared_route_private.native_project_intents ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.native_project_bindings ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.native_project_links ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.native_project_intents,ravdic_shared_route_private.native_project_bindings,ravdic_shared_route_private.native_project_links FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.native_project_intent_matches(p_owner uuid,p_chat uuid,p_branch uuid,p_round uuid,p_context jsonb) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT p_context IS NOT NULL AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_project_intents i WHERE i.round_id=p_round AND i.user_id=p_owner AND i.chat_id=p_chat AND i.branch_id=p_branch AND i.context_digest=sha256(convert_to(p_context::text,'UTF8')))
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_project_intent_matches(uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.native_project_round_fence() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.plan?'projectContext' THEN
   IF current_user<>'postgres' THEN RAISE EXCEPTION 'native project context unverified' USING ERRCODE='42501';END IF;
   IF NOT ravdic_shared_route_private.native_project_intent_matches(NEW.user_id,NEW.chat_id,NEW.branch_id,NEW.id,NEW.plan->'projectContext') THEN RAISE EXCEPTION 'native project context unverified' USING ERRCODE='42501';END IF;
  END IF;
 ELSE
  IF (OLD.plan?'projectContext' OR NEW.plan?'projectContext') AND (OLD.plan IS DISTINCT FROM NEW.plan OR OLD.id IS DISTINCT FROM NEW.id OR OLD.user_id IS DISTINCT FROM NEW.user_id OR OLD.chat_id IS DISTINCT FROM NEW.chat_id OR OLD.branch_id IS DISTINCT FROM NEW.branch_id) THEN RAISE EXCEPTION 'native project context immutable' USING ERRCODE='42501';END IF;
 END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER native_project_round_fence BEFORE INSERT OR UPDATE ON public.multi_rounds FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_project_round_fence();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_project_round_fence() FROM PUBLIC,anon,authenticated,service_role;
-- Typed user message must remain bound to the exact snapshot and round.
CREATE FUNCTION ravdic_shared_route_private.native_project_message_fence() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_project_bindings b WHERE b.message_id=OLD.id) AND (OLD.id IS DISTINCT FROM NEW.id OR OLD.user_id IS DISTINCT FROM NEW.user_id OR OLD.chat_id IS DISTINCT FROM NEW.chat_id OR OLD.branch_id IS DISTINCT FROM NEW.branch_id OR OLD.round_id IS DISTINCT FROM NEW.round_id OR OLD.role IS DISTINCT FROM NEW.role OR OLD.content IS DISTINCT FROM NEW.content) THEN RAISE EXCEPTION 'native project message immutable' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER native_project_message_fence BEFORE UPDATE ON public.multi_memory_messages FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_project_message_fence();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_project_message_fence() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.multi_041_create_with_attachments_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_batch uuid,p_plan jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_batches%ROWTYPE;models text[];manifest jsonb;actual_plan jsonb;created_id uuid;msg uuid;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF p_plan?'projectContext' AND NOT ravdic_shared_route_private.native_project_intent_matches(p_owner,p_chat,p_branch,p_round,p_plan->'projectContext') THEN RAISE EXCEPTION 'native project context unverified' USING ERRCODE='42501';END IF;
 IF NOT ravdic_shared_route_private.native_multi_upload_enabled() OR p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_batch IS NULL OR jsonb_typeof(p_plan) IS DISTINCT FROM 'object' OR p_plan?'attachments' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_plan) k WHERE k NOT IN('prompt','participants','historyMode','sharePreviousRounds','discussionMode','researchMode','projectContext')) THEN RAISE EXCEPTION 'native attachment invalid' USING ERRCODE='42501';END IF;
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

CREATE OR REPLACE FUNCTION public.multi_041_create_research_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_batch uuid,p_plan jsonb,p_query text,p_mode text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE models text[];actual_plan jsonb;q text:=btrim(p_query);r public.multi_rounds%ROWTYPE;b ravdic_shared_route_private.native_multi_research_bindings%ROWTYPE;j public.research_jobs%ROWTYPE;created uuid;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF p_plan?'projectContext' AND NOT ravdic_shared_route_private.native_project_intent_matches(p_owner,p_chat,p_branch,p_round,p_plan->'projectContext') THEN RAISE EXCEPTION 'native project context unverified' USING ERRCODE='42501';END IF;
 IF p_confirmed IS DISTINCT FROM true OR NOT ravdic_shared_route_private.native_multi_research_enabled() THEN RAISE EXCEPTION 'native research unavailable or consent missing' USING ERRCODE='42501';END IF;
 IF p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_mode IS NULL OR p_mode NOT IN('web','deep') OR q IS NULL OR length(q) NOT BETWEEN 1 AND 500 OR jsonb_typeof(p_plan) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_plan) k WHERE k NOT IN('prompt','participants','historyMode','sharePreviousRounds','discussionMode','projectContext')) THEN RAISE EXCEPTION 'native research invalid' USING ERRCODE='42501';END IF;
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

CREATE FUNCTION public.multi_041_project_capabilities_v4(p_owner uuid,p_session uuid,p_aal text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT native_project_ready AND workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 RETURN jsonb_build_object('projectHistoryVersion',1,'nativeProject',ready AND ravdic_shared_route_private.workspace_sealed(p_owner));
END $f$;
CREATE FUNCTION public.multi_041_create_project_v4(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_project uuid,p_workspace_revision bigint,p_plan jsonb,p_batch uuid,p_mode text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE cap jsonb;dig bytea;ctx jsonb;fp bytea;r public.multi_rounds%ROWTYPE;b ravdic_shared_route_private.native_project_bindings%ROWTYPE;m uuid;actual_plan jsonb;result jsonb;created uuid;j public.research_jobs%ROWTYPE;
BEGIN
 cap:=public.multi_041_project_capabilities_v4(p_owner,p_session,p_aal);
 IF cap->>'nativeProject'<>'true' THEN RAISE EXCEPTION 'native project unavailable' USING ERRCODE='42501';END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_project IS NULL OR p_workspace_revision IS NULL OR p_workspace_revision<0 OR jsonb_typeof(p_plan) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_plan) k WHERE k NOT IN('prompt','participants','historyMode','sharePreviousRounds','discussionMode')) OR jsonb_typeof(p_plan->'participants') IS DISTINCT FROM 'array' OR jsonb_typeof(p_plan->'prompt') IS DISTINCT FROM 'string' OR p_plan->>'prompt' IS DISTINCT FROM btrim(p_plan->>'prompt') OR length(p_plan->>'prompt') NOT BETWEEN 1 AND 12000 OR coalesce(p_plan->>'historyMode','') NOT IN('economy','standard','extended') OR jsonb_typeof(p_plan->'sharePreviousRounds') IS DISTINCT FROM 'boolean' OR p_plan?'discussionMode' AND coalesce(p_plan->>'discussionMode','') NOT IN('sequential','independent') THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF jsonb_array_length(p_plan->'participants') NOT BETWEEN 2 AND 15 OR (SELECT count(DISTINCT value->>'modelId') FROM jsonb_array_elements(p_plan->'participants'))<>jsonb_array_length(p_plan->'participants') OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_plan->'participants') v WHERE jsonb_typeof(v) IS DISTINCT FROM 'object' OR length(coalesce(v->>'modelId','')) NOT BETWEEN 1 AND 120) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF p_mode IS NOT NULL AND (p_mode NOT IN('web','deep') OR length(p_plan->>'prompt')>500) THEN RETURN jsonb_build_object('state','invalid');END IF;
 -- Workspace lock is always acquired before Multi owner/chat locks.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));
 PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) THEN RETURN jsonb_build_object('state','deleting');END IF;
 dig:=sha256(convert_to(jsonb_build_object('chat',p_chat,'branch',p_branch,'round',p_round,'project',p_project,'workspaceRevision',p_workspace_revision,'plan',p_plan,'batch',p_batch,'mode',p_mode)::text,'UTF8'));
 SELECT * INTO b FROM ravdic_shared_route_private.native_project_bindings WHERE round_id=p_round;
 IF FOUND THEN
  IF b.user_id IS DISTINCT FROM p_owner OR b.request_digest IS DISTINCT FROM dig THEN RETURN jsonb_build_object('state','request_conflict');END IF;
  SELECT * INTO r FROM public.multi_rounds WHERE id=p_round AND user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
  IF NOT FOUND OR sha256(convert_to((r.plan->'projectContext')::text,'UTF8')) IS DISTINCT FROM b.context_digest OR NOT EXISTS(SELECT 1 FROM public.multi_memory_messages x WHERE x.id=b.message_id AND x.user_id=p_owner AND x.chat_id=p_chat AND x.branch_id=p_branch AND x.round_id=p_round AND x.role='user' AND x.content=p_plan->>'prompt') THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
  result:=jsonb_build_object('state','replayed','roundId',p_round,'projectId',b.project_id,'workspaceRevision',b.workspace_revision);
  IF p_mode IS NOT NULL THEN
   SELECT jx.* INTO j FROM public.research_jobs jx JOIN ravdic_shared_route_private.native_multi_research_bindings rb ON rb.job_id=jx.id AND rb.round_id=p_round AND rb.user_id=p_owner WHERE jx.user_id=p_owner AND jx.native_multi_round_id=p_round AND jx.mode=p_mode AND jx.query=p_plan->>'prompt';
   IF NOT FOUND THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
   result:=result||jsonb_build_object('researchId',j.id,'researchStatus',j.status);
  END IF;
  RETURN result;
 END IF;
 IF EXISTS(SELECT 1 FROM public.multi_rounds WHERE id=p_round) THEN RETURN jsonb_build_object('state','request_conflict');END IF;
 ctx:=ravdic_shared_route_private.canonical_project_snapshot(p_owner,p_project,p_workspace_revision);
 IF ctx->>'state'<>'ready' THEN RETURN ctx;END IF;
 ctx:=ctx->'snapshot';fp:=sha256(convert_to(ctx::text,'UTF8'));
 actual_plan:=p_plan||jsonb_build_object('projectContext',ctx);
 INSERT INTO ravdic_shared_route_private.native_project_intents VALUES(p_round,p_owner,p_chat,p_branch,fp);
 IF p_mode IS NOT NULL THEN
  result:=public.multi_041_create_research_v2(p_owner,p_session,p_aal,p_chat,p_branch,p_round,p_batch,actual_plan,p_plan->>'prompt',p_mode,true);
  IF result->>'roundId' IS DISTINCT FROM p_round::text THEN RAISE EXCEPTION 'round_conflict';END IF;
 ELSE
  IF p_batch IS NULL THEN created:=public.multi_041_create(p_owner,p_chat,p_branch,p_round,actual_plan);
  ELSE created:=public.multi_041_create_with_attachments_v2(p_owner,p_session,p_aal,p_chat,p_branch,p_round,p_batch,actual_plan);END IF;
  IF created IS DISTINCT FROM p_round THEN RAISE EXCEPTION 'round_conflict';END IF;
  result:=jsonb_build_object('roundId',p_round);
 END IF;
 SELECT id INTO STRICT m FROM public.multi_memory_messages WHERE user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND round_id=p_round AND role='user' AND content=p_plan->>'prompt';
 INSERT INTO ravdic_shared_route_private.native_project_bindings VALUES(p_round,p_owner,p_chat,p_branch,m,p_project,p_workspace_revision,dig,fp);
 INSERT INTO ravdic_shared_route_private.native_project_links VALUES(p_owner,p_project,p_chat,p_branch) ON CONFLICT DO NOTHING;
 DELETE FROM ravdic_shared_route_private.native_project_intents WHERE round_id=p_round;
 RETURN result||jsonb_build_object('state','created','projectId',p_project,'workspaceRevision',p_workspace_revision);
END $f$;
CREATE FUNCTION ravdic_shared_route_private.native_project_card(p_owner uuid,p_chat uuid,p_branch uuid,p_message uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_project_bindings%ROWTYPE;r public.multi_rounds%ROWTYPE;BEGIN
 SELECT * INTO b FROM ravdic_shared_route_private.native_project_bindings WHERE message_id=p_message AND user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
 IF NOT FOUND THEN RETURN NULL;END IF;
 SELECT * INTO r FROM public.multi_rounds WHERE id=b.round_id AND user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
 IF NOT FOUND OR sha256(convert_to((r.plan->'projectContext')::text,'UTF8')) IS DISTINCT FROM b.context_digest OR NOT EXISTS(SELECT 1 FROM public.multi_memory_messages m WHERE m.id=p_message AND m.user_id=p_owner AND m.chat_id=p_chat AND m.branch_id=p_branch AND m.round_id=b.round_id AND m.role='user' AND m.content=r.plan->>'prompt') THEN RAISE EXCEPTION 'native project reference conflict' USING ERRCODE='42501';END IF;
 RETURN r.plan->'projectContext';
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_project_card(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.multi_041_project_history_required_v4(p_user uuid,p_chat uuid,p_branch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.multi_rounds r WHERE r.user_id=p_user AND r.chat_id=p_chat AND r.branch_id=p_branch AND r.plan?'projectContext')
$f$;
CREATE FUNCTION public.multi_shared_project_rows_v4(p_user uuid,p_chat uuid,p_branch uuid)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz,attachments jsonb,research_job_id uuid,citations jsonb,project_context jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at,m.attachments,m.research_job_id,m.citations,ravdic_shared_route_private.native_project_card(p_user,p_chat,p_branch,m.id)
 FROM public.multi_shared_research_rows_v3(p_user,p_chat,p_branch) m
$f$;
CREATE FUNCTION public.multi_041_restore_project_v4(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz,attachments jsonb,research_job_id uuid,citations jsonb,project_context jsonb)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats c JOIN public.multi_memory_branches b ON b.chat_id=c.id AND b.user_id=c.user_id WHERE c.user_id=p_owner AND c.id=p_chat AND b.id=p_branch) THEN RETURN;END IF;
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) THEN RAISE EXCEPTION 'native attachment chat deleting' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at,m.attachments,m.research_job_id,m.citations,m.project_context FROM public.multi_shared_project_rows_v4(p_owner,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before) ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
END $f$;
CREATE FUNCTION public.ai_shared_project_multi_chats_v4(p_expected uuid,p_project uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;r jsonb;n bigint;BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));PERFORM pg_advisory_xact_lock(hashtextextended(u::text,42));
 IF NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE id=p_project AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('chatId',chat_id,'branchId',branch_id,'title',title) ORDER BY chat_id,branch_id),'[]'::jsonb),count(*) INTO r,n FROM (
 SELECT c.id AS chat_id,l.branch_id,coalesce(c.title,'') AS title FROM ravdic_shared_route_private.native_project_links l JOIN public.multi_memory_chats c ON c.id=l.chat_id AND c.user_id=l.user_id JOIN public.multi_memory_branches b ON b.id=l.branch_id AND b.chat_id=l.chat_id AND b.user_id=l.user_id WHERE l.user_id=u AND l.project_id=p_project AND NOT ravdic_shared_route_private.native_multi_cleanup_frozen(c.id) ORDER BY c.id,l.branch_id LIMIT 101
 ) matched;
 IF n>100 THEN RETURN jsonb_build_object('state','capacity');END IF;
 RETURN jsonb_build_object('state','ready','chats',r);
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_project_capabilities_v4(uuid,uuid,text),public.multi_041_create_project_v4(uuid,uuid,text,uuid,uuid,uuid,uuid,bigint,jsonb,uuid,text,boolean),public.multi_041_project_history_required_v4(uuid,uuid,uuid),public.multi_shared_project_rows_v4(uuid,uuid,uuid),public.multi_041_restore_project_v4(uuid,uuid,text,uuid,uuid,bigint,integer),public.ai_shared_project_multi_chats_v4(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_project_capabilities_v4(uuid,uuid,text),public.multi_041_create_project_v4(uuid,uuid,text,uuid,uuid,uuid,uuid,bigint,jsonb,uuid,text,boolean),public.multi_041_project_history_required_v4(uuid,uuid,uuid),public.multi_shared_project_rows_v4(uuid,uuid,uuid),public.multi_041_restore_project_v4(uuid,uuid,text,uuid,uuid,bigint,integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_multi_chats_v4(uuid,uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.multi_041_restore_research_v3(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz,attachments jsonb,research_job_id uuid,citations jsonb)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF public.multi_041_project_history_required_v4(p_owner,p_chat,p_branch) THEN RAISE EXCEPTION 'native project history requires current client' USING ERRCODE='42501';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats c JOIN public.multi_memory_branches b ON b.chat_id=c.id AND b.user_id=c.user_id WHERE c.user_id=p_owner AND c.id=p_chat AND b.id=p_branch) THEN RETURN;END IF;
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) THEN RAISE EXCEPTION 'native attachment chat deleting' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at,m.attachments,m.research_job_id,m.citations FROM public.multi_shared_research_rows_v3(p_owner,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before) ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
END $f$;

CREATE OR REPLACE FUNCTION public.multi_041_restore(p_user uuid,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz)
 LANGUAGE plpgsql STABLE SET search_path='' AS $f$
BEGIN
 IF public.multi_041_project_history_required_v4(p_user,p_chat,p_branch) THEN RAISE EXCEPTION 'native project history requires current client' USING ERRCODE='42501';END IF;
 IF public.multi_041_research_history_required_v3(p_user,p_chat,p_branch) THEN RAISE EXCEPTION 'native research history requires current client' USING ERRCODE='42501';END IF;
 IF EXISTS(SELECT 1 FROM public.multi_memory_messages m WHERE m.user_id=p_user AND m.chat_id=p_chat AND m.branch_id=p_branch AND m.attachments<>'[]'::jsonb) THEN RAISE EXCEPTION 'native attachment history requires current client' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at FROM public.multi_shared_rows_v2(p_user,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before) ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
END $f$;
CREATE OR REPLACE FUNCTION public.multi_041_restore_rich_v2(p_user uuid,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz,attachments jsonb)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF public.multi_041_project_history_required_v4(p_user,p_chat,p_branch) THEN RAISE EXCEPTION 'native project history requires current client' USING ERRCODE='42501';END IF;
 IF public.multi_041_research_history_required_v3(p_user,p_chat,p_branch) THEN RAISE EXCEPTION 'native research history requires current client' USING ERRCODE='42501';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats c JOIN public.multi_memory_branches b ON b.chat_id=c.id AND b.user_id=c.user_id WHERE c.user_id=p_user AND c.id=p_chat AND b.id=p_branch) THEN RETURN;END IF;
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) THEN RAISE EXCEPTION 'native attachment chat deleting' USING ERRCODE='42501';END IF;
 RETURN QUERY SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at,m.attachments FROM public.multi_shared_rich_rows_v2(p_user,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before) ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
END $f$;

COMMIT;
