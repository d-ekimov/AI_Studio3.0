\set ON_ERROR_STOP on
-- Only for disposable Supabase CLI local stack. Synthetic counterparts of existing v1 interface.
CREATE SCHEMA ravdic_media_gallery_private;
CREATE TABLE public.media_generation_tasks(user_id uuid NOT NULL,id text NOT NULL,kind text NOT NULL,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),model_id text NOT NULL DEFAULT 'fixture',mode text NOT NULL DEFAULT 'text',status text NOT NULL DEFAULT 'success',archived boolean NOT NULL DEFAULT false,urls jsonb NOT NULL DEFAULT '[]',reported_cost text NOT NULL DEFAULT '99.99',PRIMARY KEY(user_id,id));
ALTER TABLE public.media_generation_tasks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.media_generation_tasks FROM anon,authenticated,service_role;
CREATE TABLE ravdic_media_gallery_private.control(singleton boolean PRIMARY KEY DEFAULT true,mode text NOT NULL DEFAULT 'disabled');
INSERT INTO ravdic_media_gallery_private.control DEFAULT VALUES;
CREATE TABLE ravdic_media_gallery_private.assets(user_id uuid NOT NULL,task_id text NOT NULL,result_index integer NOT NULL,kind text NOT NULL,state text NOT NULL,created_at timestamptz DEFAULT clock_timestamp(),source_hash text,claim_id uuid,import_inflight boolean NOT NULL DEFAULT false,object_key text,object_sha text,object_bytes bigint,object_mime text,PRIMARY KEY(user_id,task_id,result_index));
CREATE FUNCTION ravdic_media_gallery_private.worker_session(u uuid,s uuid,a text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT a IN ('aal1','aal2') AND EXISTS(SELECT 1 FROM auth.sessions z WHERE z.user_id=u AND z.id=s AND (z.not_after IS NULL OR z.not_after>now())) AND EXISTS(SELECT 1 FROM ravdic_media_gallery_private.control WHERE singleton AND mode='pilot') AND NOT EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=u AND f.status='verified' AND a<>'aal2')
$f$;
CREATE FUNCTION ravdic_media_gallery_private.authorize(u uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT u=auth.uid() AND ravdic_media_gallery_private.worker_session(u,(auth.jwt()->>'session_id')::uuid,auth.jwt()->>'aal')
$f$;
CREATE FUNCTION ravdic_media_gallery_private.expected_key(u uuid,t text,i integer,k text,s text,b bigint,m text) RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $f$
DECLARE ext text;lim bigint;BEGIN
 ext:=CASE m WHEN 'image/png' THEN 'png' WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/webp' THEN 'webp' WHEN 'video/mp4' THEN 'mp4' WHEN 'audio/mpeg' THEN 'mp3' END;
 lim:=CASE k WHEN 'image' THEN 10485760 WHEN 'video' THEN 48000000 WHEN 'audio' THEN 20971520 END;
 IF u IS NULL OR t!~'^[0-9a-f]{32}$' OR i NOT BETWEEN 0 AND 7 OR s!~'^[0-9a-f]{64}$' OR b<12 OR b>lim OR ext IS NULL OR split_part(m,'/',1)<>k THEN RAISE EXCEPTION 'fixture metadata';END IF;
 RETURN u::text||'/'||t||'/'||i::text||'/'||s||'.'||ext;
END $f$;
CREATE FUNCTION public.ai_gallery_list_v1(p_expected uuid,p_limit int,p_before_time timestamptz,p_before_task text,p_before_index int) RETURNS jsonb LANGUAGE sql AS $f$ SELECT '{"rows":[],"next":null}'::jsonb $f$;
CREATE FUNCTION public.ai_gallery_worker_begin_v1(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_claim uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j public.media_generation_tasks%ROWTYPE;a ravdic_media_gallery_private.assets%ROWTYPE;src text;h text;BEGIN
 IF NOT ravdic_media_gallery_private.worker_session(p_user,p_session,p_aal) THEN RAISE EXCEPTION 'fixture gate' USING ERRCODE='42501';END IF;
 SELECT * INTO j FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task AND status='success' AND NOT archived FOR UPDATE;
 IF NOT FOUND OR j.urls->>p_index IS NULL THEN RAISE EXCEPTION 'fixture source absent' USING ERRCODE='42501';END IF;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF FOUND THEN RETURN jsonb_build_object('claimed',false,'state',a.state);END IF;
 src:=j.urls->>p_index;h:=encode(sha256(convert_to(src,'UTF8')),'hex');
 INSERT INTO ravdic_media_gallery_private.assets(user_id,task_id,result_index,kind,state,source_hash,claim_id,import_inflight) VALUES(p_user,p_task,p_index,j.kind,'fetching',h,p_claim,true);
 RETURN jsonb_build_object('claimed',true,'state','fetching','kind',j.kind,'sourceUrl',src,'sourceHash',h,'claimId',p_claim);
END $f$;
CREATE FUNCTION public.ai_gallery_worker_complete_import_v1(p_user uuid,p_task text,p_index int,p_claim uuid,p_source_hash text,p_key text,p_sha text,p_bytes bigint,p_mime text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;st text;BEGIN
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.claim_id IS DISTINCT FROM p_claim OR a.source_hash IS DISTINCT FROM p_source_hash OR p_key IS DISTINCT FROM ravdic_media_gallery_private.expected_key(p_user,p_task,p_index,a.kind,p_sha,p_bytes,p_mime) THEN RAISE EXCEPTION 'fixture claim invalid';END IF;
 IF NOT a.import_inflight THEN RETURN CASE WHEN a.state='ready' THEN 'identical_ready' ELSE 'cleanup_required' END;END IF;
 st:=CASE WHEN a.state='deleting' THEN 'deleting' ELSE 'ready' END;
 UPDATE ravdic_media_gallery_private.assets SET state=st,import_inflight=false,object_key=p_key,object_sha=p_sha,object_bytes=p_bytes,object_mime=p_mime WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN CASE WHEN st='ready' THEN 'ready' ELSE 'cleanup_required' END;
END $f$;
CREATE FUNCTION public.ai_gallery_worker_read_v1(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF NOT ravdic_media_gallery_private.worker_session(p_user,p_session,p_aal) THEN RAISE EXCEPTION 'fixture session' USING ERRCODE='42501';END IF;
 RETURN (SELECT jsonb_build_object('objectKey',a.object_key,'sha',a.object_sha,'bytes',a.object_bytes,'mime',a.object_mime,'kind',a.kind) FROM ravdic_media_gallery_private.assets a JOIN public.media_generation_tasks j ON (j.user_id,j.id)=(a.user_id,a.task_id) WHERE a.user_id=p_user AND a.task_id=p_task AND a.result_index=p_index AND a.state='ready' AND NOT j.archived);
END $f$;
CREATE FUNCTION public.ai_gallery_worker_remove_v1(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_confirmed boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;BEGIN
 IF NOT ravdic_media_gallery_private.worker_session(p_user,p_session,p_aal) OR NOT p_confirmed THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501';END IF;
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501';END IF;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.state='deleted' THEN RETURN jsonb_build_object('state','deleted','objectKey',NULL,'pendingImport',false);END IF;
 UPDATE ravdic_media_gallery_private.assets SET state='deleting' WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN jsonb_build_object('state','deleting','objectKey',a.object_key,'pendingImport',a.import_inflight);
END $f$;
CREATE FUNCTION public.ai_gallery_worker_complete_delete_v1(p_user uuid,p_task text,p_index integer,p_key text,p_confirm_absent boolean) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF NOT p_confirm_absent THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501';END IF;
 UPDATE ravdic_media_gallery_private.assets SET state='deleted',object_key=NULL,object_sha=NULL,object_bytes=NULL,object_mime=NULL WHERE user_id=p_user AND task_id=p_task AND result_index=p_index AND state='deleting' AND NOT import_inflight AND object_key IS NOT DISTINCT FROM p_key;
 RETURN FOUND;
END $f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_media_gallery_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ai_gallery_list_v1(uuid,int,timestamptz,text,int),public.ai_gallery_worker_begin_v1(uuid,uuid,text,text,int,uuid),public.ai_gallery_worker_complete_import_v1(uuid,text,int,uuid,text,text,text,bigint,text),public.ai_gallery_worker_read_v1(uuid,uuid,text,text,int),public.ai_gallery_worker_remove_v1(uuid,uuid,text,text,int,boolean),public.ai_gallery_worker_complete_delete_v1(uuid,text,int,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
\ir gallery-sync-v2-fixture.sql
\ir gallery-storage-proof-fixture.sql
\ir gallery-worker-v2-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_gallery_sync_capability_v2(uuid),public.ai_gallery_list_v2(uuid,integer,timestamptz,text,integer),public.ai_gallery_eligible_v2(uuid,integer,timestamptz,text,integer),public.ai_gallery_archive_status_v2(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_gallery_worker_begin_v2(uuid,uuid,text,text,integer,uuid),public.ai_gallery_worker_prepare_v2(uuid,uuid,text,text,integer,uuid,text,text,text,bigint,text),public.ai_gallery_worker_inspect_import_v2(uuid,uuid,text,text,integer),public.ai_gallery_worker_finish_import_v2(uuid,uuid,text,text,integer,uuid,text,text,text,bigint,text),public.ai_gallery_worker_abandon_v2(uuid,uuid,text,text,integer,uuid),public.ai_gallery_worker_read_v3(uuid,uuid,text,text,integer),public.ai_gallery_worker_claim_delete_v2(uuid,uuid,text,text,integer,boolean,uuid),public.ai_gallery_worker_finish_delete_v2(uuid,uuid,text,text,integer,text,uuid,text,uuid,boolean) TO service_role;
NOTIFY pgrst,'reload schema';
