-- Default-disabled native Multi attachment binding; service-only round creation.
BEGIN;
ALTER TABLE ravdic_shared_route_private.native_multi_batches ADD COLUMN model_ids text[] NOT NULL DEFAULT ARRAY[]::text[];
CREATE FUNCTION ravdic_shared_route_private.native_multi_models_valid(p_models text[]) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT coalesce(cardinality(p_models) BETWEEN 2 AND 3 AND array_ndims(p_models)=1 AND (SELECT count(DISTINCT x)=cardinality(p_models) AND bool_and(x IN('gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash')) FROM unnest(p_models) x),false)
$f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.native_multi_batch_result(p_owner uuid,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_batches%ROWTYPE;items jsonb;BEGIN
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND batch_id=p_batch;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('item',item_id,'name',name,'mime',mime,'size',size,'state',state) ORDER BY ordinal),'[]') INTO items FROM ravdic_shared_route_private.native_multi_items WHERE user_id=p_owner AND batch_id=p_batch;
 RETURN jsonb_build_object('state',b.state,'batch',b.batch_id,'chatId',b.chat_id,'branchId',b.branch_id,'roundId',b.round_id,'modelIds',to_jsonb(b.model_ids),'items',items);
END $f$;
CREATE FUNCTION public.multi_041_upload_prepare_v3(p_expected uuid,p_chat uuid,p_branch uuid,p_round uuid,p_request uuid,p_files jsonb,p_models text[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;b ravdic_shared_route_private.native_multi_batches%ROWTYPE;r jsonb;bid uuid;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 IF NOT ravdic_shared_route_private.native_multi_upload_enabled() THEN RAISE EXCEPTION 'Native Multi upload unavailable' USING ERRCODE='42501';END IF;
 IF NOT ravdic_shared_route_private.native_multi_models_valid(p_models) THEN RETURN jsonb_build_object('state','model_unavailable');END IF;
 IF p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_request IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=u AND request_id=p_request FOR UPDATE;
 IF FOUND THEN IF b.model_ids IS DISTINCT FROM p_models THEN RETURN jsonb_build_object('state','request_conflict');END IF;RETURN public.multi_041_upload_prepare_v2(u,p_chat,p_branch,p_round,p_request,p_files);END IF;
 r:=public.multi_041_upload_prepare_v2(u,p_chat,p_branch,p_round,p_request,p_files);
 IF r->>'state'<>'prepared' THEN RETURN r;END IF;
 bid:=(r->>'batch')::uuid;
 UPDATE ravdic_shared_route_private.native_multi_batches SET model_ids=p_models WHERE user_id=u AND batch_id=bid AND cardinality(model_ids)=0;
 IF NOT FOUND THEN RAISE EXCEPTION 'Native Multi model binding changed' USING ERRCODE='40001';END IF;
 RETURN ravdic_shared_route_private.native_multi_batch_result(u,bid);
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_models_valid(text[]) FROM PUBLIC,anon,authenticated,service_role;
REVOKE EXECUTE ON FUNCTION public.multi_041_upload_prepare_v2(uuid,uuid,uuid,uuid,uuid,jsonb) FROM authenticated;
REVOKE ALL ON FUNCTION public.multi_041_upload_prepare_v3(uuid,uuid,uuid,uuid,uuid,jsonb,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_upload_prepare_v3(uuid,uuid,uuid,uuid,uuid,jsonb,text[]) TO authenticated;
CREATE FUNCTION ravdic_shared_route_private.native_multi_verified_manifest(p_owner uuid,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f jsonb;n bigint;BEGIN
 SELECT count(*),coalesce(jsonb_agg(jsonb_build_object('path',i.path,'name',i.name,'mime',i.mime,'size',i.size) ORDER BY i.ordinal),'[]') INTO n,f FROM ravdic_shared_route_private.native_multi_items i WHERE i.user_id=p_owner AND i.batch_id=p_batch;
 IF n NOT BETWEEN 1 AND 4 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items i WHERE i.user_id=p_owner AND i.batch_id=p_batch AND (i.state<>'received' OR i.object_id IS NULL OR i.sha!~'^[0-9a-f]{64}$' OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=i.path AND o.archived_at IS NULL AND NOT coalesce(o.is_delete_marker,false) AND o.id=i.object_id AND o.version IS NOT DISTINCT FROM i.object_version AND o.metadata->>'size'=i.size::text AND o.metadata->>'mimetype'=i.mime))) THEN RETURN NULL;END IF;
 RETURN f;
END $f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_round_allowed(p_owner uuid,p_chat uuid,p_branch uuid,p_round uuid,p_plan jsonb,p_internal boolean) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_batches%ROWTYPE;manifest jsonb;
BEGIN
 IF NOT (p_plan?'attachments') THEN
  RETURN NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE round_id=p_round OR (user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND state NOT IN('consumed','cancelled')));
 END IF;
 IF p_internal IS DISTINCT FROM true OR NOT ravdic_shared_route_private.native_multi_upload_enabled() THEN RETURN false;END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND round_id=p_round AND state='ready';
 IF NOT FOUND OR current_setting('ravdic.native_multi_bound_batch',true) IS DISTINCT FROM b.batch_id::text THEN RETURN false;END IF;
 manifest:=ravdic_shared_route_private.native_multi_verified_manifest(p_owner,b.batch_id);
 RETURN manifest IS NOT NULL AND p_plan->'attachments'=manifest;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_verified_manifest(uuid,uuid),ravdic_shared_route_private.native_multi_round_allowed(uuid,uuid,uuid,uuid,jsonb,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.native_multi_round_allowed(uuid,uuid,uuid,uuid,jsonb,boolean) TO service_role;
CREATE FUNCTION ravdic_shared_route_private.native_multi_round_fence() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF TG_OP='UPDATE' THEN
  IF OLD.plan IS DISTINCT FROM NEW.plan AND (OLD.plan?'attachments' OR NEW.plan?'attachments') THEN RAISE EXCEPTION 'native attachment plan immutable' USING ERRCODE='42501';END IF;
  RETURN NEW;
 END IF;
 IF NOT ravdic_shared_route_private.native_multi_round_allowed(NEW.user_id,NEW.chat_id,NEW.branch_id,NEW.id,NEW.plan,current_user='postgres') THEN RAISE EXCEPTION 'native attachment batch pending or unverified' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER native_multi_round_fence BEFORE INSERT OR UPDATE OF plan ON public.multi_rounds FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_round_fence();
CREATE FUNCTION ravdic_shared_route_private.native_multi_message_fence() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE r public.multi_rounds%ROWTYPE;BEGIN
 IF TG_OP='INSERT' THEN IF NEW.attachments<>'[]'::jsonb THEN RAISE EXCEPTION 'native attachment message requires verified binding' USING ERRCODE='42501';END IF;RETURN NEW;END IF;
 IF NEW.attachments IS NOT DISTINCT FROM OLD.attachments THEN RETURN NEW;END IF;
 SELECT * INTO r FROM public.multi_rounds WHERE id=NEW.round_id AND user_id=NEW.user_id AND chat_id=NEW.chat_id AND branch_id=NEW.branch_id;
 IF current_user<>'postgres' OR OLD.attachments<>'[]'::jsonb OR NEW.role<>'user' OR r.id IS NULL OR NEW.attachments IS DISTINCT FROM r.plan->'attachments' OR NOT ravdic_shared_route_private.native_multi_round_allowed(NEW.user_id,NEW.chat_id,NEW.branch_id,NEW.round_id,r.plan,true) THEN RAISE EXCEPTION 'native attachment message immutable' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER native_multi_message_fence BEFORE INSERT OR UPDATE OF attachments ON public.multi_memory_messages FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_message_fence();
CREATE FUNCTION ravdic_shared_route_private.native_multi_delete_allowed(p_owner uuid,p_chat uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=p_owner AND chat_id=p_chat AND state NOT IN('consumed','cancelled')) AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_attachments WHERE user_id=p_owner AND chat_id=p_chat)
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_delete_allowed(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.native_multi_delete_allowed(uuid,uuid) TO service_role;
CREATE FUNCTION ravdic_shared_route_private.native_multi_chat_delete_fence() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN IF NOT ravdic_shared_route_private.native_multi_delete_allowed(OLD.user_id,OLD.id) THEN RAISE EXCEPTION 'native attachment cleanup required' USING ERRCODE='42501';END IF;RETURN OLD;END $f$;
CREATE TRIGGER native_multi_chat_delete_fence BEFORE DELETE ON public.multi_memory_chats FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.native_multi_chat_delete_fence();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_round_fence(),ravdic_shared_route_private.native_multi_message_fence(),ravdic_shared_route_private.native_multi_chat_delete_fence() FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.multi_041_create_with_attachments_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_batch uuid,p_plan jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_batches%ROWTYPE;models text[];manifest jsonb;actual_plan jsonb;created_id uuid;msg uuid;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF NOT ravdic_shared_route_private.native_multi_upload_enabled() OR p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_batch IS NULL OR jsonb_typeof(p_plan) IS DISTINCT FROM 'object' OR p_plan?'attachments' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_plan) k WHERE k NOT IN('prompt','participants','historyMode','sharePreviousRounds','discussionMode')) THEN RAISE EXCEPTION 'native attachment invalid' USING ERRCODE='42501';END IF;
 IF jsonb_typeof(p_plan->'participants') IS DISTINCT FROM 'array' OR jsonb_typeof(p_plan->'prompt') IS DISTINCT FROM 'string' OR length(btrim(p_plan->>'prompt')) NOT BETWEEN 1 AND 12000 OR p_plan->>'prompt'<>btrim(p_plan->>'prompt') OR coalesce(p_plan->>'historyMode','') NOT IN('economy','standard','extended') OR jsonb_typeof(p_plan->'sharePreviousRounds') IS DISTINCT FROM 'boolean' OR p_plan?'discussionMode' AND coalesce(p_plan->>'discussionMode','') NOT IN('sequential','independent') THEN RAISE EXCEPTION 'native attachment invalid' USING ERRCODE='42501';END IF;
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
REVOKE ALL ON FUNCTION public.multi_041_create_with_attachments_v2(uuid,uuid,text,uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_create_with_attachments_v2(uuid,uuid,text,uuid,uuid,uuid,uuid,jsonb) TO service_role;
COMMIT;
