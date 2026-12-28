-- Review draft only; do not apply automatically. Existing media tasks are not modified.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $pre$ BEGIN
 IF to_regnamespace('ravdic_media_gallery_private') IS NOT NULL OR EXISTS(SELECT 1 FROM storage.buckets WHERE id='ai-studio-private-gallery')
 OR to_regprocedure('public.ai_gallery_authorize_v1(uuid)') IS NOT NULL OR to_regprocedure('public.ai_gallery_list_v1(uuid,integer,timestamptz,text,integer)') IS NOT NULL THEN RAISE EXCEPTION 'Gallery rollout drift'; END IF;
 IF (SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid='public.media_generation_tasks'::regclass AND contype='p') IS DISTINCT FROM 'PRIMARY KEY (user_id, id)' THEN RAISE EXCEPTION 'Media task identity drift'; END IF;
 IF to_regprocedure('ravdic_mobile_session_gate_private.current_account(uuid)') IS NULL OR to_regclass('auth.sessions') IS NULL OR to_regclass('auth.users') IS NULL OR to_regclass('auth.mfa_factors') IS NULL THEN RAISE EXCEPTION 'Current session dependencies unavailable'; END IF;
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='storage.objects'::regclass) OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='storage.buckets'::regclass) THEN RAISE EXCEPTION 'Storage RLS unavailable'; END IF;
END $pre$;
CREATE SCHEMA ravdic_media_gallery_private;
REVOKE ALL ON SCHEMA ravdic_media_gallery_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ravdic_media_gallery_private.assets(
 user_id uuid NOT NULL,task_id text NOT NULL,result_index integer NOT NULL CHECK(result_index BETWEEN 0 AND 7),
 kind text NOT NULL CHECK(kind IN('image','video','audio')),source_hash text NOT NULL CHECK(source_hash ~ '^[0-9a-f]{64}$'),
 state text NOT NULL CHECK(state IN('fetching','ready','review_required','deleting','deleted')),
 claim_id uuid,import_inflight boolean NOT NULL,
 object_key text,object_sha text,object_bytes bigint,object_mime text,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(user_id,task_id,result_index),
 FOREIGN KEY(user_id,task_id) REFERENCES public.media_generation_tasks(user_id,id) ON DELETE RESTRICT,
 CHECK(state<>'ready' OR (NOT import_inflight AND object_key IS NOT NULL AND object_sha IS NOT NULL AND object_bytes>0 AND object_mime IS NOT NULL)),
 CHECK(state<>'deleted' OR (NOT import_inflight AND object_key IS NULL AND object_sha IS NULL AND object_bytes IS NULL AND object_mime IS NULL)),
 UNIQUE(object_key)
);
ALTER TABLE ravdic_media_gallery_private.assets ENABLE ROW LEVEL SECURITY;
-- All functions are trusted server-only candidates. Caller must independently verify current user session.
CREATE FUNCTION ravdic_media_gallery_private.source(p_user uuid,p_task text,p_index integer) RETURNS text LANGUAGE plpgsql STABLE SET search_path=''
AS $f$ DECLARE value text;BEGIN
 SELECT urls->>p_index INTO value FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task AND status='success' AND NOT archived AND jsonb_typeof(urls)='array' AND jsonb_typeof(urls->p_index)='string';
 RETURN value;
END $f$;
CREATE FUNCTION ravdic_media_gallery_private.digest_text(v text) RETURNS text LANGUAGE sql IMMUTABLE STRICT SET search_path=''
AS $f$ SELECT encode(sha256(convert_to(v,'UTF8')),'hex') $f$;
CREATE FUNCTION ravdic_media_gallery_private.begin_import(p_user uuid,p_task text,p_index integer,p_claim uuid) RETURNS jsonb LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE job public.media_generation_tasks%ROWTYPE; old ravdic_media_gallery_private.assets%ROWTYPE; url text; h text;
BEGIN
 IF p_user IS NULL OR p_task IS NULL OR p_task !~ '^[0-9a-f]{32}$' OR p_index IS NULL OR p_index NOT BETWEEN 0 AND 7 OR p_claim IS NULL THEN RAISE EXCEPTION 'Invalid gallery identity' USING ERRCODE='22023'; END IF;
 SELECT * INTO job FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 IF NOT FOUND OR job.kind NOT IN('image','video','audio') THEN RAISE EXCEPTION 'Gallery source unavailable' USING ERRCODE='22023';END IF;
 SELECT * INTO old FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF FOUND THEN RETURN jsonb_build_object('claimed',false,'state',old.state); END IF;
 url:=ravdic_media_gallery_private.source(p_user,p_task,p_index); IF url IS NULL THEN RAISE EXCEPTION 'Gallery source unavailable' USING ERRCODE='22023';END IF;
 h:=ravdic_media_gallery_private.digest_text(url);
 INSERT INTO ravdic_media_gallery_private.assets(user_id,task_id,result_index,kind,source_hash,state,claim_id,import_inflight) VALUES(p_user,p_task,p_index,job.kind,h,'fetching',p_claim,true);
 RETURN jsonb_build_object('claimed',true,'state','fetching','kind',job.kind,'sourceUrl',url,'sourceHash',h,'claimId',p_claim);
END $f$;
CREATE FUNCTION ravdic_media_gallery_private.expected_key(p_user uuid,p_task text,p_index integer,p_kind text,p_sha text,p_bytes bigint,p_mime text) RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path=''
AS $f$
DECLARE ext text; lim bigint;
BEGIN
 IF p_user IS NULL OR p_task IS NULL OR p_task !~ '^[0-9a-f]{32}$' OR p_index IS NULL OR p_index NOT BETWEEN 0 AND 7 OR p_sha IS NULL OR p_sha !~ '^[0-9a-f]{64}$' OR p_bytes IS NULL OR p_bytes<12 THEN RAISE EXCEPTION 'Invalid asset metadata' USING ERRCODE='22023';END IF;
 CASE p_kind
 WHEN 'image' THEN lim:=10485760;ext:=CASE p_mime WHEN 'image/png' THEN 'png' WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/webp' THEN 'webp' END;
 WHEN 'video' THEN lim:=48000000;ext:=CASE p_mime WHEN 'video/mp4' THEN 'mp4' END;
 WHEN 'audio' THEN lim:=20971520;ext:=CASE p_mime WHEN 'audio/mpeg' THEN 'mp3' END;
 ELSE RAISE EXCEPTION 'Invalid asset kind' USING ERRCODE='22023';END CASE;
 IF ext IS NULL OR p_bytes>lim THEN RAISE EXCEPTION 'Invalid asset size or type' USING ERRCODE='22023';END IF;
 RETURN p_user::text||'/'||p_task||'/'||p_index::text||'/'||p_sha||'.'||ext;
END $f$;
CREATE FUNCTION ravdic_media_gallery_private.complete_import(p_user uuid,p_task text,p_index integer,p_claim uuid,p_source_hash text,p_key text,p_sha text,p_bytes bigint,p_mime text) RETURNS text
LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE; expected text; next_state text; current_source text;
BEGIN
 -- Consistent lock order: task then asset, including deletion.
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.claim_id IS DISTINCT FROM p_claim OR a.source_hash IS DISTINCT FROM p_source_hash THEN RAISE EXCEPTION 'Gallery claim mismatch' USING ERRCODE='22023'; END IF;
 expected:=ravdic_media_gallery_private.expected_key(p_user,p_task,p_index,a.kind,p_sha,p_bytes,p_mime);
 IF p_key IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Gallery object path mismatch' USING ERRCODE='22023';END IF;
 IF NOT a.import_inflight THEN
  IF a.state='ready' AND (a.object_key,a.object_sha,a.object_bytes,a.object_mime) IS NOT DISTINCT FROM (p_key,p_sha,p_bytes,p_mime) THEN RETURN 'identical_ready'; END IF;
  IF a.state='deleting' AND a.object_key=p_key THEN RETURN 'cleanup_required';END IF;
  RAISE EXCEPTION 'Gallery claim no longer active' USING ERRCODE='22023';
 END IF;
 current_source:=ravdic_media_gallery_private.source(p_user,p_task,p_index);
 next_state:=CASE WHEN a.state='deleting' THEN 'deleting' WHEN a.state='fetching' AND ravdic_media_gallery_private.digest_text(current_source)=a.source_hash THEN 'ready' ELSE 'review_required' END;
 UPDATE ravdic_media_gallery_private.assets SET state=next_state,import_inflight=false,object_key=p_key,object_sha=p_sha,object_bytes=p_bytes,object_mime=p_mime WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN CASE next_state WHEN 'deleting' THEN 'cleanup_required' ELSE next_state END;
END $f$;
CREATE FUNCTION ravdic_media_gallery_private.fail_import(p_user uuid,p_task text,p_index integer,p_claim uuid,p_no_object_verified boolean) RETURNS text LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;
BEGIN
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.claim_id IS DISTINCT FROM p_claim OR NOT a.import_inflight OR p_no_object_verified IS NULL THEN RAISE EXCEPTION 'Gallery claim mismatch' USING ERRCODE='22023'; END IF;
 UPDATE ravdic_media_gallery_private.assets SET state=CASE WHEN a.state='deleting' THEN 'deleting' ELSE 'review_required' END,import_inflight=NOT p_no_object_verified WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN CASE WHEN p_no_object_verified THEN 'no_object_verified' ELSE 'review_required' END;
END $f$;
CREATE FUNCTION ravdic_media_gallery_private.begin_delete(p_user uuid,p_task text,p_index integer,p_confirmed boolean) RETURNS jsonb LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE job public.media_generation_tasks%ROWTYPE; a ravdic_media_gallery_private.assets%ROWTYPE; url text;
BEGIN
 IF p_user IS NULL OR p_task IS NULL OR p_task !~ '^[0-9a-f]{32}$' OR p_index IS NULL OR p_index NOT BETWEEN 0 AND 7 OR p_confirmed IS DISTINCT FROM true THEN RAISE EXCEPTION 'Gallery deletion needs explicit confirmation' USING ERRCODE='22023';END IF;
 SELECT * INTO job FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown gallery item' USING ERRCODE='22023';END IF;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND THEN
  url:=ravdic_media_gallery_private.source(p_user,p_task,p_index);IF url IS NULL THEN RAISE EXCEPTION 'Unknown gallery item' USING ERRCODE='22023';END IF;
  INSERT INTO ravdic_media_gallery_private.assets(user_id,task_id,result_index,kind,source_hash,state,import_inflight) VALUES(p_user,p_task,p_index,job.kind,ravdic_media_gallery_private.digest_text(url),'deleted',false);
  RETURN jsonb_build_object('state','deleted','objectKey',NULL,'pendingImport',false);
 END IF;
 IF a.state='deleted' THEN RETURN jsonb_build_object('state','deleted','objectKey',NULL,'pendingImport',false);END IF;
 UPDATE ravdic_media_gallery_private.assets SET state='deleting' WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN jsonb_build_object('state','deleting','objectKey',a.object_key,'pendingImport',a.import_inflight);
END $f$;
CREATE FUNCTION ravdic_media_gallery_private.complete_delete(p_user uuid,p_task text,p_index integer,p_key text,p_confirm_absent boolean) RETURNS boolean LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;
BEGIN
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR p_confirm_absent IS DISTINCT FROM true THEN RAISE EXCEPTION 'Unconfirmed gallery removal' USING ERRCODE='22023';END IF;
 IF a.state='deleted' THEN RETURN false; END IF;
 IF a.state<>'deleting' OR a.import_inflight OR a.object_key IS DISTINCT FROM p_key THEN RAISE EXCEPTION 'Unconfirmed gallery removal' USING ERRCODE='22023'; END IF;
 UPDATE ravdic_media_gallery_private.assets SET state='deleted',object_key=NULL,object_sha=NULL,object_bytes=NULL,object_mime=NULL WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN true;
END $f$;
CREATE FUNCTION ravdic_media_gallery_private.list_ready(p_user uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path=''
AS $f$ SELECT coalesce(jsonb_agg(jsonb_build_object('taskId',a.task_id,'index',a.result_index,'kind',a.kind,'bytes',a.object_bytes,'mime',a.object_mime,'createdAt',a.created_at,'model',j.model_id,'mode',j.mode,'reportedProviderCost',CASE WHEN j.reported_cost ~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' THEN j.reported_cost ELSE NULL END,'userChargeMinor',NULL) ORDER BY a.created_at DESC,a.task_id,a.result_index),'[]'::jsonb)
FROM ravdic_media_gallery_private.assets a JOIN public.media_generation_tasks j ON (j.user_id,j.id)=(a.user_id,a.task_id)
WHERE a.user_id=p_user AND a.state='ready' AND NOT j.archived $f$;
CREATE FUNCTION ravdic_media_gallery_private.private_read_key(p_user uuid,p_task text,p_index integer) RETURNS jsonb LANGUAGE sql STABLE SET search_path=''
AS $f$ SELECT jsonb_build_object('objectKey',a.object_key,'sha',a.object_sha,'bytes',a.object_bytes,'mime',a.object_mime,'kind',a.kind)
FROM ravdic_media_gallery_private.assets a JOIN public.media_generation_tasks j ON (j.user_id,j.id)=(a.user_id,a.task_id)
WHERE a.user_id=p_user AND a.task_id=p_task AND a.result_index=p_index AND a.state='ready' AND NOT j.archived $f$;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_media_gallery_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_media_gallery_private FROM PUBLIC,anon,authenticated,service_role;

-- Do not grant clients direct bucket access or signed URL capability. Existing buckets unaffected.
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES('ai-studio-private-gallery','ai-studio-private-gallery',false,48000000,ARRAY['image/png','image/jpeg','image/webp','video/mp4','audio/mpeg']::text[]);
CREATE POLICY ai_studio_gallery_deny_direct_objects ON storage.objects AS RESTRICTIVE FOR ALL TO anon,authenticated
USING(bucket_id<>'ai-studio-private-gallery') WITH CHECK(bucket_id<>'ai-studio-private-gallery');
CREATE POLICY ai_studio_gallery_deny_direct_bucket ON storage.buckets AS RESTRICTIVE FOR ALL TO anon,authenticated
USING(id<>'ai-studio-private-gallery') WITH CHECK(id<>'ai-studio-private-gallery');
CREATE TABLE ravdic_media_gallery_private.control(singleton boolean PRIMARY KEY CHECK(singleton),mode text NOT NULL CHECK(mode IN('disabled','pilot','registered')),max_gallery_bytes bigint NOT NULL DEFAULT 800000000 CHECK(max_gallery_bytes BETWEEN 1 AND 900000000));
INSERT INTO ravdic_media_gallery_private.control VALUES(true,'disabled');
CREATE TABLE ravdic_media_gallery_private.pilot_accounts(user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE);
ALTER TABLE ravdic_media_gallery_private.control ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_media_gallery_private.pilot_accounts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_media_gallery_private FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_media_gallery_private.eligible(p_user uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $f$ SELECT COALESCE((SELECT mode='registered' OR (mode='pilot' AND EXISTS(SELECT 1 FROM ravdic_media_gallery_private.pilot_accounts WHERE user_id=p_user)) FROM ravdic_media_gallery_private.control WHERE singleton),false) $f$;
CREATE FUNCTION ravdic_media_gallery_private.authorize(p_expected uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.eligible(p_expected) AND ravdic_mobile_session_gate_private.current_account(p_expected) IS TRUE $f$;
CREATE FUNCTION ravdic_media_gallery_private.list_for_current(p_expected uuid,p_limit integer,p_before_time timestamptz DEFAULT NULL,p_before_task text DEFAULT NULL,p_before_index integer DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$ DECLARE out jsonb; BEGIN
 IF ravdic_media_gallery_private.authorize(p_expected) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 50 OR ((p_before_time IS NULL)<>(p_before_task IS NULL)) OR ((p_before_time IS NULL)<>(p_before_index IS NULL))
 OR (p_before_time IS NOT NULL AND (NOT isfinite(p_before_time) OR p_before_task !~ '^[0-9a-f]{32}$' OR p_before_index NOT BETWEEN 0 AND 7)) THEN RAISE EXCEPTION 'Invalid gallery page' USING ERRCODE='22023'; END IF;
 IF p_before_time IS NOT NULL AND NOT EXISTS(SELECT 1 FROM ravdic_media_gallery_private.assets a JOIN public.media_generation_tasks j ON (j.user_id,j.id)=(a.user_id,a.task_id) WHERE a.user_id=p_expected AND a.task_id=p_before_task AND a.result_index=p_before_index AND a.created_at=p_before_time AND a.state='ready' AND NOT j.archived) THEN RAISE EXCEPTION 'Invalid gallery cursor' USING ERRCODE='22023'; END IF;
 WITH page AS MATERIALIZED (
 SELECT a.task_id,a.result_index,a.kind,a.object_bytes,a.object_mime,a.created_at,j.model_id,j.mode,j.reported_cost
 FROM ravdic_media_gallery_private.assets a JOIN public.media_generation_tasks j ON (j.user_id,j.id)=(a.user_id,a.task_id)
 WHERE a.user_id=p_expected AND a.state='ready' AND NOT j.archived AND (p_before_time IS NULL OR (a.created_at,a.task_id,a.result_index)<(p_before_time,p_before_task,p_before_index))
 ORDER BY a.created_at DESC,a.task_id DESC,a.result_index DESC LIMIT p_limit+1
 ), head AS (SELECT * FROM page ORDER BY created_at DESC,task_id DESC,result_index DESC LIMIT p_limit)
 SELECT jsonb_build_object('rows',coalesce((SELECT jsonb_agg(jsonb_build_object('taskId',task_id,'index',result_index,'kind',kind,'bytes',object_bytes,'mime',object_mime,'createdAt',created_at,'model',model_id,'mode',mode,'reportedProviderCost',CASE WHEN reported_cost ~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' THEN reported_cost ELSE NULL END,'userChargeMinor',NULL) ORDER BY created_at DESC,task_id DESC,result_index DESC) FROM head),'[]'::jsonb),
 'next',CASE WHEN (SELECT count(*) FROM page)>p_limit THEN (SELECT jsonb_build_object('createdAt',created_at,'taskId',task_id,'index',result_index) FROM head ORDER BY created_at,task_id,result_index LIMIT 1) ELSE NULL END) INTO out;
 RETURN out;
END $f$;
CREATE FUNCTION public.ai_gallery_authorize_v1(p_expected uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.authorize(p_expected) $f$;
CREATE FUNCTION public.ai_gallery_list_v1(p_expected uuid,p_limit integer DEFAULT 40,p_before_time timestamptz DEFAULT NULL,p_before_task text DEFAULT NULL,p_before_index integer DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.list_for_current(p_expected,p_limit,p_before_time,p_before_task,p_before_index) $f$;
-- Trusted server only: session ID and AAL come from a verified bearer JWT, not request body.
CREATE FUNCTION ravdic_media_gallery_private.worker_session(p_user uuid,p_session uuid,p_aal text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT ravdic_media_gallery_private.eligible(p_user) AND p_user IS NOT NULL AND p_session IS NOT NULL AND p_aal IN('aal1','aal2')
 AND EXISTS(SELECT 1 FROM auth.sessions s JOIN auth.users u ON u.id=s.user_id
   WHERE s.id=p_session AND s.user_id=p_user AND s.oauth_client_id IS NULL AND (s.not_after IS NULL OR s.not_after>statement_timestamp())
   AND u.deleted_at IS NULL AND u.is_anonymous IS false AND (u.banned_until IS NULL OR u.banned_until<=statement_timestamp())
   AND (u.email_confirmed_at IS NOT NULL OR u.phone_confirmed_at IS NOT NULL)
   AND (NOT EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=u.id AND f.status::text='verified') OR (p_aal='aal2' AND s.aal::text='aal2'))) IS TRUE
$f$;
CREATE FUNCTION ravdic_media_gallery_private.worker_begin(p_user uuid,p_session uuid,p_aal text,p_task text,p_index int,p_claim uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$ DECLARE cap bigint; mode_now text; used numeric; out jsonb; BEGIN
 -- One locked control row serializes NEW reservations. Reconciliation can only reduce the reserved upper bound.
 SELECT max_gallery_bytes,mode INTO cap,mode_now FROM ravdic_media_gallery_private.control WHERE singleton FOR UPDATE;
 IF mode_now IS NULL OR mode_now='disabled' OR ravdic_media_gallery_private.worker_session(p_user,p_session,p_aal) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501'; END IF;
 out:=ravdic_media_gallery_private.begin_import(p_user,p_task,p_index,p_claim);
 IF out->>'claimed'='true' THEN
  SELECT coalesce(sum(CASE WHEN import_inflight THEN CASE kind WHEN 'image' THEN 10485760 WHEN 'video' THEN 48000000 WHEN 'audio' THEN 20971520 END ELSE coalesce(object_bytes,0) END),0)
  INTO used FROM ravdic_media_gallery_private.assets;
  IF used>cap THEN RAISE EXCEPTION 'Gallery storage budget reached' USING ERRCODE='22023'; END IF;
 END IF;
 RETURN out;
END $f$;
CREATE FUNCTION ravdic_media_gallery_private.worker_read(p_user uuid,p_session uuid,p_aal text,p_task text,p_index int) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$ BEGIN IF ravdic_media_gallery_private.worker_session(p_user,p_session,p_aal) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501'; END IF;
 RETURN ravdic_media_gallery_private.private_read_key(p_user,p_task,p_index);
END $f$;
CREATE FUNCTION ravdic_media_gallery_private.worker_remove(p_user uuid,p_session uuid,p_aal text,p_task text,p_index int,p_confirmed boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$ BEGIN IF ravdic_media_gallery_private.worker_session(p_user,p_session,p_aal) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501'; END IF;
 RETURN ravdic_media_gallery_private.begin_delete(p_user,p_task,p_index,p_confirmed);
END $f$;
-- Finishing already-claimed work or a confirmed remove is allowed to reconcile after session revocation.
-- The primitive validates the immutable claim/state and exact digest/path. Never starts a new import.
CREATE FUNCTION ravdic_media_gallery_private.worker_complete_import(p_user uuid,p_task text,p_index int,p_claim uuid,p_source_hash text,p_key text,p_sha text,p_bytes bigint,p_mime text) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.complete_import(p_user,p_task,p_index,p_claim,p_source_hash,p_key,p_sha,p_bytes,p_mime) $f$;
CREATE FUNCTION ravdic_media_gallery_private.worker_fail_import(p_user uuid,p_task text,p_index int,p_claim uuid,p_no_object_verified boolean) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.fail_import(p_user,p_task,p_index,p_claim,p_no_object_verified) $f$;
CREATE FUNCTION ravdic_media_gallery_private.worker_complete_delete(p_user uuid,p_task text,p_index int,p_key text,p_confirm_absent boolean) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.complete_delete(p_user,p_task,p_index,p_key,p_confirm_absent) $f$;
CREATE FUNCTION public.ai_gallery_worker_begin_v1(p_user uuid,p_session uuid,p_aal text,p_task text,p_index int,p_claim uuid) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.worker_begin(p_user,p_session,p_aal,p_task,p_index,p_claim) $f$;
CREATE FUNCTION public.ai_gallery_worker_read_v1(p_user uuid,p_session uuid,p_aal text,p_task text,p_index int) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.worker_read(p_user,p_session,p_aal,p_task,p_index) $f$;
CREATE FUNCTION public.ai_gallery_worker_remove_v1(p_user uuid,p_session uuid,p_aal text,p_task text,p_index int,p_confirmed boolean) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.worker_remove(p_user,p_session,p_aal,p_task,p_index,p_confirmed) $f$;
CREATE FUNCTION public.ai_gallery_worker_complete_import_v1(p_user uuid,p_task text,p_index int,p_claim uuid,p_source_hash text,p_key text,p_sha text,p_bytes bigint,p_mime text) RETURNS text LANGUAGE sql SECURITY INVOKER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.worker_complete_import(p_user,p_task,p_index,p_claim,p_source_hash,p_key,p_sha,p_bytes,p_mime) $f$;
CREATE FUNCTION public.ai_gallery_worker_fail_import_v1(p_user uuid,p_task text,p_index int,p_claim uuid,p_no_object_verified boolean) RETURNS text LANGUAGE sql SECURITY INVOKER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.worker_fail_import(p_user,p_task,p_index,p_claim,p_no_object_verified) $f$;
CREATE FUNCTION public.ai_gallery_worker_complete_delete_v1(p_user uuid,p_task text,p_index int,p_key text,p_confirm_absent boolean) RETURNS boolean LANGUAGE sql SECURITY INVOKER SET search_path=''
AS $f$ SELECT ravdic_media_gallery_private.worker_complete_delete(p_user,p_task,p_index,p_key,p_confirm_absent) $f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_media_gallery_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ai_gallery_authorize_v1(uuid),public.ai_gallery_list_v1(uuid,integer,timestamptz,text,integer),
public.ai_gallery_worker_begin_v1(uuid,uuid,text,text,int,uuid),public.ai_gallery_worker_read_v1(uuid,uuid,text,text,int),public.ai_gallery_worker_remove_v1(uuid,uuid,text,text,int,boolean),
public.ai_gallery_worker_complete_import_v1(uuid,text,int,uuid,text,text,text,bigint,text),public.ai_gallery_worker_fail_import_v1(uuid,text,int,uuid,boolean),public.ai_gallery_worker_complete_delete_v1(uuid,text,int,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA ravdic_media_gallery_private TO authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_media_gallery_private.authorize(uuid),ravdic_media_gallery_private.list_for_current(uuid,integer,timestamptz,text,integer),public.ai_gallery_authorize_v1(uuid),public.ai_gallery_list_v1(uuid,integer,timestamptz,text,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION ravdic_media_gallery_private.worker_begin(uuid,uuid,text,text,int,uuid),ravdic_media_gallery_private.worker_read(uuid,uuid,text,text,int),ravdic_media_gallery_private.worker_remove(uuid,uuid,text,text,int,boolean),
ravdic_media_gallery_private.worker_complete_import(uuid,text,int,uuid,text,text,text,bigint,text),ravdic_media_gallery_private.worker_fail_import(uuid,text,int,uuid,boolean),ravdic_media_gallery_private.worker_complete_delete(uuid,text,int,text,boolean),
public.ai_gallery_worker_begin_v1(uuid,uuid,text,text,int,uuid),public.ai_gallery_worker_read_v1(uuid,uuid,text,text,int),public.ai_gallery_worker_remove_v1(uuid,uuid,text,text,int,boolean),
public.ai_gallery_worker_complete_import_v1(uuid,text,int,uuid,text,text,text,bigint,text),public.ai_gallery_worker_fail_import_v1(uuid,text,int,uuid,boolean),public.ai_gallery_worker_complete_delete_v1(uuid,text,int,text,boolean) TO service_role;
DO $post$ BEGIN
 IF (SELECT mode FROM ravdic_media_gallery_private.control WHERE singleton) IS DISTINCT FROM 'disabled' OR EXISTS(SELECT 1 FROM ravdic_media_gallery_private.pilot_accounts)
 OR (SELECT public FROM storage.buckets WHERE id='ai-studio-private-gallery') IS DISTINCT FROM false
 OR EXISTS(SELECT 1 FROM ravdic_media_gallery_private.assets) THEN RAISE EXCEPTION 'Gallery closed rollout invariant'; END IF;
END $post$;
ROLLBACK;
