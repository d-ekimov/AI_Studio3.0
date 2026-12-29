-- Isolated candidate: one owned cloud gallery, no provider URLs/prompts or provider costs in gallery responses.
-- Requires existing gallery and media task schema. Default off and rollback; no production installation.
BEGIN;
ALTER TABLE ravdic_media_gallery_private.control ADD COLUMN sync_read_ready boolean NOT NULL DEFAULT false;
ALTER TABLE ravdic_media_gallery_private.control ADD COLUMN sync_write_ready boolean NOT NULL DEFAULT false;

CREATE FUNCTION ravdic_media_gallery_private.sync_authorized(p_expected uuid,p_write boolean DEFAULT false) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT p_expected IS NOT NULL AND ravdic_media_gallery_private.authorize(p_expected) IS TRUE
 AND coalesce((SELECT sync_read_ready AND (NOT p_write OR sync_write_ready) FROM ravdic_media_gallery_private.control WHERE singleton),false)
$f$;
REVOKE ALL ON FUNCTION ravdic_media_gallery_private.sync_authorized(uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.ai_gallery_sync_capability_v2(p_expected uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT jsonb_build_object('version',2,'enabled',ravdic_media_gallery_private.sync_authorized(p_expected,false),'writeEnabled',ravdic_media_gallery_private.sync_authorized(p_expected,true))
$f$;

-- Same ready-row shape as existing gallery clients. Costs are not guessed; provider cost is not
-- disclosed to ordinary users and the unified user charge remains null until verified billing exists.
CREATE FUNCTION public.ai_gallery_list_v2(p_expected uuid,p_limit integer DEFAULT 40,p_before_time timestamptz DEFAULT NULL,p_before_task text DEFAULT NULL,p_before_index integer DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE r jsonb;rows jsonb;BEGIN
 IF NOT ravdic_media_gallery_private.sync_authorized(p_expected,false) THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501';END IF;
 r:=public.ai_gallery_list_v1(p_expected,p_limit,p_before_time,p_before_task,p_before_index);
 IF jsonb_typeof(r->'rows') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid gallery page' USING ERRCODE='22023';END IF;
 SELECT coalesce(jsonb_agg((v-'reportedProviderCost'-'userChargeMinor')||jsonb_build_object('reportedProviderCost',NULL,'userChargeMinor',NULL) ORDER BY ord),'[]'::jsonb) INTO rows FROM jsonb_array_elements(r->'rows') WITH ORDINALITY AS j(v,ord);
 RETURN jsonb_build_object('state','ok','rows',rows,'next',r->'next');
END $f$;

-- Owned completed results that have not yet been materialized, or need explicit reconciliation.
-- Stable keyset cursor uses task creation, task ID, result index; never exposes the result URL or prompt.
CREATE FUNCTION public.ai_gallery_eligible_v2(p_expected uuid,p_limit integer DEFAULT 20,p_before_time timestamptz DEFAULT NULL,p_before_task text DEFAULT NULL,p_before_index integer DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE r jsonb;BEGIN
 IF NOT ravdic_media_gallery_private.sync_authorized(p_expected,true) THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501';END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 50 OR ((p_before_time IS NULL)<>(p_before_task IS NULL)) OR ((p_before_time IS NULL)<>(p_before_index IS NULL)) OR (p_before_time IS NOT NULL AND (NOT isfinite(p_before_time) OR p_before_task!~'^[0-9a-f]{32}$' OR p_before_index NOT BETWEEN 0 AND 7)) THEN RAISE EXCEPTION 'Invalid gallery cursor' USING ERRCODE='22023';END IF;
 -- Cursor identity remains valid after eligible item is saved/deleted/archived, so paging does not skip
 -- unrelated results when another device changes the state. Only the exact owned task/time is accepted.
 IF p_before_time IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.media_generation_tasks WHERE user_id=p_expected AND id=p_before_task AND created_at=p_before_time) THEN RAISE EXCEPTION 'Invalid gallery cursor' USING ERRCODE='22023';END IF;
 WITH eligible AS MATERIALIZED(
 SELECT j.id task_id,(u.ord-1)::integer result_index,j.kind,j.created_at,j.model_id,j.mode,
 CASE a.state WHEN 'fetching' THEN 'pending_import' WHEN 'review_required' THEN 'review_required' WHEN 'deleting' THEN 'deleting' ELSE 'eligible' END status
 FROM public.media_generation_tasks j
 CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(j.urls)='array' THEN CASE WHEN jsonb_array_length(j.urls)<=8 THEN j.urls ELSE '[]'::jsonb END ELSE '[]'::jsonb END) WITH ORDINALITY AS u(value,ord)
 LEFT JOIN ravdic_media_gallery_private.assets a ON a.user_id=j.user_id AND a.task_id=j.id AND a.result_index=u.ord-1
 WHERE j.user_id=p_expected AND j.status='success' AND NOT j.archived AND j.kind IN('image','video','audio')
 AND j.id~'^[0-9a-f]{32}$' AND length(j.model_id) BETWEEN 1 AND 100 AND length(j.mode) BETWEEN 1 AND 100
 AND jsonb_typeof(u.value)='string' AND length(u.value#>>'{}') BETWEEN 1 AND 8192 AND (u.value#>>'{}') LIKE 'https://%'
 AND (a.state IS NULL OR a.state IN('fetching','review_required','deleting'))
 AND (p_before_time IS NULL OR (j.created_at,j.id,(u.ord-1)::integer)<(p_before_time,p_before_task,p_before_index))
 ORDER BY j.created_at DESC,j.id DESC,u.ord DESC LIMIT p_limit+1
 ),head AS (SELECT * FROM eligible ORDER BY created_at DESC,task_id DESC,result_index DESC LIMIT p_limit)
 SELECT jsonb_build_object('state','ok','items',coalesce((SELECT jsonb_agg(jsonb_build_object('taskId',task_id,'index',result_index,'kind',kind,'model',model_id,'mode',mode,'createdAt',created_at,'state',status) ORDER BY created_at DESC,task_id DESC,result_index DESC) FROM head),'[]'::jsonb),
 'next',CASE WHEN (SELECT count(*) FROM eligible)>p_limit THEN (SELECT jsonb_build_object('createdAt',created_at,'taskId',task_id,'index',result_index) FROM head ORDER BY created_at,task_id,result_index LIMIT 1) ELSE NULL END) INTO r;
 RETURN r;
END $f$;

-- An archive currently clears task URLs and hides gallery rows. Prevent orphaned private bytes: a
-- live/pending gallery copy must be explicitly deleted and reconciled first. UPDATE holds the task
-- row lock; the existing import/complete/delete worker also locks task row before asset, so concurrent
-- archive/import cannot hide a live object. This guard remains active even when feature flag is off.
CREATE FUNCTION ravdic_media_gallery_private.guard_task_archive_v2() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF OLD.archived IS FALSE AND NEW.archived IS TRUE AND EXISTS(SELECT 1 FROM ravdic_media_gallery_private.assets a WHERE a.user_id=OLD.user_id AND a.task_id=OLD.id AND (a.state<>'deleted' OR a.import_inflight OR a.object_key IS NOT NULL)) THEN
  RAISE EXCEPTION 'gallery_cleanup_required' USING ERRCODE='P0001';
 END IF;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION ravdic_media_gallery_private.guard_task_archive_v2() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER ravdic_gallery_task_archive_guard BEFORE UPDATE OF archived ON public.media_generation_tasks FOR EACH ROW EXECUTE FUNCTION ravdic_media_gallery_private.guard_task_archive_v2();

CREATE FUNCTION public.ai_gallery_archive_status_v2(p_expected uuid,p_task text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE data jsonb;BEGIN
 IF NOT ravdic_media_gallery_private.sync_authorized(p_expected,false) THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501';END IF;
 IF p_task IS NULL OR p_task!~'^[0-9a-f]{32}$' THEN RAISE EXCEPTION 'Invalid gallery task' USING ERRCODE='22023';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.media_generation_tasks WHERE user_id=p_expected AND id=p_task) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('index',result_index,'state',state) ORDER BY result_index),'[]'::jsonb) INTO data FROM ravdic_media_gallery_private.assets WHERE user_id=p_expected AND task_id=p_task AND (state<>'deleted' OR import_inflight OR object_key IS NOT NULL);
 RETURN jsonb_build_object('state',CASE WHEN jsonb_array_length(data)>0 THEN 'cleanup_required' ELSE 'clear' END,'items',data);
END $f$;
REVOKE ALL ON FUNCTION public.ai_gallery_sync_capability_v2(uuid),public.ai_gallery_list_v2(uuid,integer,timestamptz,text,integer),public.ai_gallery_eligible_v2(uuid,integer,timestamptz,text,integer),public.ai_gallery_archive_status_v2(uuid,text) FROM PUBLIC,anon,authenticated,service_role;
-- Future authenticated EXECUTE only after exact review; no grants in this draft.
ROLLBACK;
