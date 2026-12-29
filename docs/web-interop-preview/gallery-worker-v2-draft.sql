-- Default rollback; candidate depends on gallery-sync-v2 and gallery-storage-proof drafts.
BEGIN;
ALTER TABLE ravdic_media_gallery_private.assets ADD COLUMN planned_import jsonb,ADD COLUMN cleanup_claim uuid;
-- Ready page cursor survives deleting the last visible row on another device. Tombstones retain
-- original created_at/task/index and are cursor evidence but never returned as ready results.
CREATE OR REPLACE FUNCTION public.ai_gallery_list_v2(p_expected uuid,p_limit integer DEFAULT 40,p_before_time timestamptz DEFAULT NULL,p_before_task text DEFAULT NULL,p_before_index integer DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE r jsonb;BEGIN
 IF NOT ravdic_media_gallery_private.sync_authorized(p_expected,false) THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501';END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 50 OR ((p_before_time IS NULL)<>(p_before_task IS NULL)) OR ((p_before_time IS NULL)<>(p_before_index IS NULL)) OR (p_before_time IS NOT NULL AND (NOT isfinite(p_before_time) OR p_before_task!~'^[0-9a-f]{32}$' OR p_before_index NOT BETWEEN 0 AND 7)) THEN RAISE EXCEPTION 'Invalid gallery page' USING ERRCODE='22023';END IF;
 IF p_before_time IS NOT NULL AND NOT EXISTS(SELECT 1 FROM ravdic_media_gallery_private.assets WHERE user_id=p_expected AND task_id=p_before_task AND result_index=p_before_index AND created_at=p_before_time) THEN RAISE EXCEPTION 'Invalid gallery cursor' USING ERRCODE='22023';END IF;
 WITH page AS MATERIALIZED(SELECT a.task_id,a.result_index,a.kind,a.object_bytes,a.object_mime,a.created_at,j.model_id,j.mode
 FROM ravdic_media_gallery_private.assets a JOIN public.media_generation_tasks j ON (j.user_id,j.id)=(a.user_id,a.task_id)
 WHERE a.user_id=p_expected AND a.state='ready' AND NOT j.archived AND (p_before_time IS NULL OR (a.created_at,a.task_id,a.result_index)<(p_before_time,p_before_task,p_before_index))
 ORDER BY a.created_at DESC,a.task_id DESC,a.result_index DESC LIMIT p_limit+1),
 head AS (SELECT * FROM page ORDER BY created_at DESC,task_id DESC,result_index DESC LIMIT p_limit)
 SELECT jsonb_build_object('state','ok','rows',coalesce((SELECT jsonb_agg(jsonb_build_object('taskId',task_id,'index',result_index,'kind',kind,'bytes',object_bytes,'mime',object_mime,'createdAt',created_at,'model',model_id,'mode',mode,'reportedProviderCost',NULL,'userChargeMinor',NULL) ORDER BY created_at DESC,task_id DESC,result_index DESC) FROM head),'[]'::jsonb),
 'next',CASE WHEN (SELECT count(*) FROM page)>p_limit THEN (SELECT jsonb_build_object('createdAt',created_at,'taskId',task_id,'index',result_index) FROM head ORDER BY created_at,task_id,result_index LIMIT 1) ELSE NULL END) INTO r;
 RETURN r;
END $f$;

CREATE FUNCTION ravdic_media_gallery_private.sync_worker_gate(u uuid,s uuid,a text,w boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF ravdic_media_gallery_private.worker_session(u,s,a) IS DISTINCT FROM true OR NOT ravdic_media_gallery_private.gallery_bucket_proven() OR NOT coalesce((SELECT sync_read_ready AND (NOT w OR sync_write_ready) FROM ravdic_media_gallery_private.control WHERE singleton),false) THEN
  RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501';
 END IF;
END $f$;
CREATE FUNCTION public.ai_gallery_worker_begin_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_claim uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM ravdic_media_gallery_private.sync_worker_gate(p_user,p_session,p_aal,true);
 RETURN public.ai_gallery_worker_begin_v1(p_user,p_session,p_aal,p_task,p_index,p_claim);
END $f$;
-- Durable one-shot upload intent. Only the original claim may prepare; a replay never grants upload.
CREATE FUNCTION public.ai_gallery_worker_prepare_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_claim uuid,p_source_hash text,p_key text,p_sha text,p_bytes bigint,p_mime text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;d jsonb;BEGIN
 PERFORM ravdic_media_gallery_private.sync_worker_gate(p_user,p_session,p_aal,true);
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.claim_id IS DISTINCT FROM p_claim OR a.source_hash IS DISTINCT FROM p_source_hash OR a.state<>'fetching' OR NOT a.import_inflight OR p_key IS DISTINCT FROM ravdic_media_gallery_private.expected_key(p_user,p_task,p_index,a.kind,p_sha,p_bytes,p_mime) THEN RAISE EXCEPTION 'Gallery import unavailable' USING ERRCODE='42501';END IF;
 d:=jsonb_build_object('claimId',p_claim,'sourceHash',p_source_hash,'objectKey',p_key,'sha',p_sha,'bytes',p_bytes,'mime',p_mime,'kind',a.kind);
 IF a.planned_import IS NOT NULL THEN
  IF a.planned_import IS DISTINCT FROM d THEN RAISE EXCEPTION 'Gallery intent changed' USING ERRCODE='42501';END IF;
  RETURN jsonb_build_object('upload',false);
 END IF;
 UPDATE ravdic_media_gallery_private.assets SET planned_import=d WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN jsonb_build_object('upload',true);
END $f$;
CREATE FUNCTION public.ai_gallery_worker_inspect_import_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;BEGIN
 PERFORM ravdic_media_gallery_private.sync_worker_gate(p_user,p_session,p_aal,true);
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 IF NOT FOUND THEN RETURN NULL;END IF;
 RETURN jsonb_build_object('state',a.state,'intent',CASE WHEN a.import_inflight THEN a.planned_import ELSE NULL END);
END $f$;
CREATE FUNCTION public.ai_gallery_worker_finish_import_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_claim uuid,p_source_hash text,p_key text,p_sha text,p_bytes bigint,p_mime text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;BEGIN
 PERFORM ravdic_media_gallery_private.sync_worker_gate(p_user,p_session,p_aal,true);
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.planned_import IS DISTINCT FROM jsonb_build_object('claimId',p_claim,'sourceHash',p_source_hash,'objectKey',p_key,'sha',p_sha,'bytes',p_bytes,'mime',p_mime,'kind',a.kind) THEN RAISE EXCEPTION 'Gallery intent mismatch' USING ERRCODE='42501';END IF;
 RETURN public.ai_gallery_worker_complete_import_v1(p_user,p_task,p_index,p_claim,p_source_hash,p_key,p_sha,p_bytes,p_mime);
END $f$;
-- Invalid source before any storage intent can be failed safely. An uncertain upload never calls this.
CREATE FUNCTION public.ai_gallery_worker_abandon_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_claim uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;BEGIN
 PERFORM ravdic_media_gallery_private.sync_worker_gate(p_user,p_session,p_aal,true);
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.claim_id IS DISTINCT FROM p_claim OR a.planned_import IS NOT NULL OR a.object_key IS NOT NULL OR NOT a.import_inflight THEN RETURN false;END IF;
 UPDATE ravdic_media_gallery_private.assets SET import_inflight=false,state=CASE WHEN state='deleting' THEN 'deleting' ELSE 'review_required' END WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN true;
END $f$;
-- Wrapper for current exact read; gate checked again immediately before returning bytes.
CREATE FUNCTION public.ai_gallery_worker_read_v3(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM ravdic_media_gallery_private.sync_worker_gate(p_user,p_session,p_aal,false);
 RETURN public.ai_gallery_worker_read_v2(p_user,p_session,p_aal,p_task,p_index);
END $f$;
-- Serialize physical removal authorization; if the request/response is lost, only exact absence
-- reconciliation is allowed. No blind resend, no new claim for a possibly still-running delete.
CREATE FUNCTION public.ai_gallery_worker_claim_delete_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_confirmed boolean,p_claim uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;r jsonb;first_claim boolean;BEGIN
 PERFORM ravdic_media_gallery_private.sync_worker_gate(p_user,p_session,p_aal,true);
 IF p_claim IS NULL OR p_confirmed IS DISTINCT FROM true THEN RAISE EXCEPTION 'Gallery confirmation required' USING ERRCODE='42501';END IF;
 r:=public.ai_gallery_worker_remove_v2(p_user,p_session,p_aal,p_task,p_index,true);
 IF r->>'state'<>'deleting' THEN RETURN r;END IF;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.import_inflight THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 first_claim:=a.cleanup_claim IS NULL;
 IF first_claim THEN UPDATE ravdic_media_gallery_private.assets SET cleanup_claim=p_claim WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;END IF;
 RETURN r||jsonb_build_object('deleteAllowed',first_claim AND r->>'objectPresent'='true','cleanupClaim',coalesce(a.cleanup_claim,p_claim));
END $f$;
CREATE FUNCTION public.ai_gallery_worker_finish_delete_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_key text,p_storage_id uuid,p_storage_version text,p_claim uuid,p_confirm_absent boolean) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;BEGIN
 PERFORM ravdic_media_gallery_private.sync_worker_gate(p_user,p_session,p_aal,true);
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.cleanup_claim IS DISTINCT FROM p_claim OR p_claim IS NULL THEN RAISE EXCEPTION 'Gallery cleanup claim mismatch' USING ERRCODE='42501';END IF;
 IF a.state='deleted' THEN RETURN false;END IF;
 RETURN public.ai_gallery_worker_complete_delete_v2(p_user,p_session,p_aal,p_task,p_index,p_key,p_storage_id,p_storage_version,p_confirm_absent);
END $f$;
REVOKE ALL ON FUNCTION ravdic_media_gallery_private.sync_worker_gate(uuid,uuid,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ai_gallery_worker_begin_v2(uuid,uuid,text,text,integer,uuid),public.ai_gallery_worker_prepare_v2(uuid,uuid,text,text,integer,uuid,text,text,text,bigint,text),public.ai_gallery_worker_inspect_import_v2(uuid,uuid,text,text,integer),public.ai_gallery_worker_finish_import_v2(uuid,uuid,text,text,integer,uuid,text,text,text,bigint,text),public.ai_gallery_worker_abandon_v2(uuid,uuid,text,text,integer,uuid),public.ai_gallery_worker_read_v3(uuid,uuid,text,text,integer),public.ai_gallery_worker_claim_delete_v2(uuid,uuid,text,text,integer,boolean,uuid),public.ai_gallery_worker_finish_delete_v2(uuid,uuid,text,text,integer,text,uuid,text,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
-- Future release must grant ONLY the v2/v3 gateway RPCs to service and remove legacy worker grants
-- once the old worker is retired; existing v1 RPCs remain internal dependencies of wrappers.
ROLLBACK;
