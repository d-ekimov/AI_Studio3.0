\set ON_ERROR_STOP on
DO $g$ BEGIN IF current_database()<>'ravdic_gallery_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'fixture-only database required';END IF;END $g$;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
-- Reduced exact observed media-task identities and lifecycle, no real prompts, URLs or records.
CREATE TABLE public.media_generation_tasks(user_id uuid NOT NULL,id text NOT NULL,kind text NOT NULL,model_id text NOT NULL,mode text NOT NULL,status text NOT NULL,urls jsonb NOT NULL,reported_cost text,archived boolean NOT NULL DEFAULT false,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(user_id,id));
CREATE SCHEMA gallery_private;
REVOKE ALL ON SCHEMA gallery_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE gallery_private.assets(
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
ALTER TABLE gallery_private.assets ENABLE ROW LEVEL SECURITY;
-- All functions are trusted server-only candidates. Caller must independently verify current user session.
CREATE FUNCTION gallery_private.source(p_user uuid,p_task text,p_index integer) RETURNS text LANGUAGE plpgsql STABLE SET search_path=''
AS $f$ DECLARE value text;BEGIN
 SELECT urls->>p_index INTO value FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task AND status='success' AND NOT archived AND jsonb_typeof(urls)='array' AND jsonb_typeof(urls->p_index)='string';
 RETURN value;
END $f$;
CREATE FUNCTION gallery_private.digest_text(v text) RETURNS text LANGUAGE sql IMMUTABLE STRICT SET search_path=''
AS $f$ SELECT encode(sha256(convert_to(v,'UTF8')),'hex') $f$;
CREATE FUNCTION gallery_private.begin_import(p_user uuid,p_task text,p_index integer,p_claim uuid) RETURNS jsonb LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE job public.media_generation_tasks%ROWTYPE; old gallery_private.assets%ROWTYPE; url text; h text;
BEGIN
 IF p_user IS NULL OR p_task IS NULL OR p_task !~ '^[0-9a-f]{32}$' OR p_index IS NULL OR p_index NOT BETWEEN 0 AND 7 OR p_claim IS NULL THEN RAISE EXCEPTION 'Invalid gallery identity' USING ERRCODE='22023'; END IF;
 SELECT * INTO job FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 IF NOT FOUND OR job.kind NOT IN('image','video','audio') THEN RAISE EXCEPTION 'Gallery source unavailable' USING ERRCODE='22023';END IF;
 SELECT * INTO old FROM gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF FOUND THEN RETURN jsonb_build_object('claimed',false,'state',old.state); END IF;
 url:=gallery_private.source(p_user,p_task,p_index); IF url IS NULL THEN RAISE EXCEPTION 'Gallery source unavailable' USING ERRCODE='22023';END IF;
 h:=gallery_private.digest_text(url);
 INSERT INTO gallery_private.assets(user_id,task_id,result_index,kind,source_hash,state,claim_id,import_inflight) VALUES(p_user,p_task,p_index,job.kind,h,'fetching',p_claim,true);
 RETURN jsonb_build_object('claimed',true,'state','fetching','kind',job.kind,'sourceUrl',url,'sourceHash',h,'claimId',p_claim);
END $f$;
CREATE FUNCTION gallery_private.expected_key(p_user uuid,p_task text,p_index integer,p_kind text,p_sha text,p_bytes bigint,p_mime text) RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path=''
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
CREATE FUNCTION gallery_private.complete_import(p_user uuid,p_task text,p_index integer,p_claim uuid,p_source_hash text,p_key text,p_sha text,p_bytes bigint,p_mime text) RETURNS text
LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE a gallery_private.assets%ROWTYPE; expected text; next_state text; current_source text;
BEGIN
 -- Consistent lock order: task then asset, including deletion.
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.claim_id IS DISTINCT FROM p_claim OR a.source_hash IS DISTINCT FROM p_source_hash THEN RAISE EXCEPTION 'Gallery claim mismatch' USING ERRCODE='22023'; END IF;
 expected:=gallery_private.expected_key(p_user,p_task,p_index,a.kind,p_sha,p_bytes,p_mime);
 IF p_key IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Gallery object path mismatch' USING ERRCODE='22023';END IF;
 IF NOT a.import_inflight THEN
  IF a.state='ready' AND (a.object_key,a.object_sha,a.object_bytes,a.object_mime) IS NOT DISTINCT FROM (p_key,p_sha,p_bytes,p_mime) THEN RETURN 'identical_ready'; END IF;
  IF a.state='deleting' AND a.object_key=p_key THEN RETURN 'cleanup_required';END IF;
  RAISE EXCEPTION 'Gallery claim no longer active' USING ERRCODE='22023';
 END IF;
 current_source:=gallery_private.source(p_user,p_task,p_index);
 next_state:=CASE WHEN a.state='deleting' THEN 'deleting' WHEN a.state='fetching' AND gallery_private.digest_text(current_source)=a.source_hash THEN 'ready' ELSE 'review_required' END;
 UPDATE gallery_private.assets SET state=next_state,import_inflight=false,object_key=p_key,object_sha=p_sha,object_bytes=p_bytes,object_mime=p_mime WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN CASE next_state WHEN 'deleting' THEN 'cleanup_required' ELSE next_state END;
END $f$;
CREATE FUNCTION gallery_private.fail_import(p_user uuid,p_task text,p_index integer,p_claim uuid,p_no_object_verified boolean) RETURNS text LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE a gallery_private.assets%ROWTYPE;
BEGIN
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR a.claim_id IS DISTINCT FROM p_claim OR NOT a.import_inflight OR p_no_object_verified IS NULL THEN RAISE EXCEPTION 'Gallery claim mismatch' USING ERRCODE='22023'; END IF;
 UPDATE gallery_private.assets SET state=CASE WHEN a.state='deleting' THEN 'deleting' ELSE 'review_required' END,import_inflight=NOT p_no_object_verified WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN CASE WHEN p_no_object_verified THEN 'no_object_verified' ELSE 'review_required' END;
END $f$;
CREATE FUNCTION gallery_private.begin_delete(p_user uuid,p_task text,p_index integer,p_confirmed boolean) RETURNS jsonb LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE job public.media_generation_tasks%ROWTYPE; a gallery_private.assets%ROWTYPE; url text;
BEGIN
 IF p_user IS NULL OR p_task IS NULL OR p_task !~ '^[0-9a-f]{32}$' OR p_index IS NULL OR p_index NOT BETWEEN 0 AND 7 OR p_confirmed IS DISTINCT FROM true THEN RAISE EXCEPTION 'Gallery deletion needs explicit confirmation' USING ERRCODE='22023';END IF;
 SELECT * INTO job FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown gallery item' USING ERRCODE='22023';END IF;
 SELECT * INTO a FROM gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND THEN
  url:=gallery_private.source(p_user,p_task,p_index);IF url IS NULL THEN RAISE EXCEPTION 'Unknown gallery item' USING ERRCODE='22023';END IF;
  INSERT INTO gallery_private.assets(user_id,task_id,result_index,kind,source_hash,state,import_inflight) VALUES(p_user,p_task,p_index,job.kind,gallery_private.digest_text(url),'deleted',false);
  RETURN jsonb_build_object('state','deleted','objectKey',NULL,'pendingImport',false);
 END IF;
 IF a.state='deleted' THEN RETURN jsonb_build_object('state','deleted','objectKey',NULL,'pendingImport',false);END IF;
 UPDATE gallery_private.assets SET state='deleting' WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN jsonb_build_object('state','deleting','objectKey',a.object_key,'pendingImport',a.import_inflight);
END $f$;
CREATE FUNCTION gallery_private.complete_delete(p_user uuid,p_task text,p_index integer,p_key text,p_confirm_absent boolean) RETURNS boolean LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE a gallery_private.assets%ROWTYPE;
BEGIN
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND OR p_confirm_absent IS DISTINCT FROM true THEN RAISE EXCEPTION 'Unconfirmed gallery removal' USING ERRCODE='22023';END IF;
 IF a.state='deleted' THEN RETURN false; END IF;
 IF a.state<>'deleting' OR a.import_inflight OR a.object_key IS DISTINCT FROM p_key THEN RAISE EXCEPTION 'Unconfirmed gallery removal' USING ERRCODE='22023'; END IF;
 UPDATE gallery_private.assets SET state='deleted',object_key=NULL,object_sha=NULL,object_bytes=NULL,object_mime=NULL WHERE user_id=p_user AND task_id=p_task AND result_index=p_index;
 RETURN true;
END $f$;
CREATE FUNCTION gallery_private.list_ready(p_user uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path=''
AS $f$ SELECT coalesce(jsonb_agg(jsonb_build_object('taskId',a.task_id,'index',a.result_index,'kind',a.kind,'bytes',a.object_bytes,'mime',a.object_mime,'createdAt',a.created_at,'model',j.model_id,'mode',j.mode,'reportedProviderCost',CASE WHEN j.reported_cost ~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' THEN j.reported_cost ELSE NULL END,'userChargeMinor',NULL) ORDER BY a.created_at DESC,a.task_id,a.result_index),'[]'::jsonb)
FROM gallery_private.assets a JOIN public.media_generation_tasks j ON (j.user_id,j.id)=(a.user_id,a.task_id)
WHERE a.user_id=p_user AND a.state='ready' AND NOT j.archived $f$;
CREATE FUNCTION gallery_private.private_read_key(p_user uuid,p_task text,p_index integer) RETURNS jsonb LANGUAGE sql STABLE SET search_path=''
AS $f$ SELECT jsonb_build_object('objectKey',a.object_key,'sha',a.object_sha,'bytes',a.object_bytes,'mime',a.object_mime,'kind',a.kind)
FROM gallery_private.assets a JOIN public.media_generation_tasks j ON (j.user_id,j.id)=(a.user_id,a.task_id)
WHERE a.user_id=p_user AND a.task_id=p_task AND a.result_index=p_index AND a.state='ready' AND NOT j.archived $f$;
REVOKE ALL ON ALL TABLES IN SCHEMA gallery_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA gallery_private FROM PUBLIC,anon,authenticated,service_role;
