\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE SCHEMA ravdic_media_gallery_private;
CREATE SCHEMA storage;
CREATE TABLE storage.buckets(id text PRIMARY KEY,public boolean NOT NULL,file_size_limit bigint,versioning_status text NOT NULL);
INSERT INTO storage.buckets VALUES('ai-studio-private-gallery',false,48000000,'DISABLED');
CREATE TABLE storage.objects(id uuid PRIMARY KEY,bucket_id text,name text,version text,metadata jsonb,archived_at timestamptz,is_delete_marker boolean DEFAULT false);
CREATE TABLE public.media_generation_tasks(user_id uuid,id text,PRIMARY KEY(user_id,id));
CREATE TABLE ravdic_media_gallery_private.assets(user_id uuid NOT NULL,task_id text NOT NULL,result_index integer NOT NULL,kind text NOT NULL,state text NOT NULL,import_inflight boolean NOT NULL DEFAULT false,object_key text,object_sha text,object_bytes bigint,object_mime text,PRIMARY KEY(user_id,task_id,result_index));
-- Synthetic counterparts of existing service gates and worker wrappers; no production function source.
CREATE FUNCTION ravdic_media_gallery_private.expected_key(u uuid,t text,i int,k text,s text,b bigint,m text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$ SELECT u::text||'/'||t||'/'||i::text||'/'||s||'.png' $f$;
CREATE FUNCTION ravdic_media_gallery_private.worker_session(u uuid,s uuid,a text) RETURNS boolean LANGUAGE sql STABLE AS $f$ SELECT u='11111111-1111-4111-8111-111111111111'::uuid AND s='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81'::uuid AND a='aal2' $f$;
CREATE FUNCTION public.ai_gallery_worker_read_v1(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER AS $f$
BEGIN IF NOT ravdic_media_gallery_private.worker_session(p_user,p_session,p_aal) THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501';END IF;
 RETURN (SELECT jsonb_build_object('objectKey',object_key,'sha',object_sha,'bytes',object_bytes,'mime',object_mime,'kind',kind) FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index AND state='ready');
END $f$;
CREATE FUNCTION public.ai_gallery_worker_remove_v1(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_confirmed boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;BEGIN
 IF NOT ravdic_media_gallery_private.worker_session(p_user,p_session,p_aal) OR NOT p_confirmed THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501';END IF;
 UPDATE ravdic_media_gallery_private.assets SET state='deleting' WHERE user_id=p_user AND task_id=p_task AND result_index=p_index RETURNING * INTO a;
 RETURN jsonb_build_object('state',a.state,'objectKey',a.object_key,'pendingImport',a.import_inflight);
END $f$;
CREATE FUNCTION public.ai_gallery_worker_complete_delete_v1(p_user uuid,p_task text,p_index integer,p_key text,p_confirm_absent boolean) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER AS $f$
BEGIN IF NOT p_confirm_absent THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501';END IF;
 UPDATE ravdic_media_gallery_private.assets SET state='deleted',object_key=NULL,object_sha=NULL,object_bytes=NULL,object_mime=NULL WHERE user_id=p_user AND task_id=p_task AND result_index=p_index AND state='deleting' AND object_key IS NOT DISTINCT FROM p_key;
 RETURN FOUND;
END $f$;
\ir gallery-storage-proof-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_gallery_worker_read_v2(uuid,uuid,text,text,integer),public.ai_gallery_worker_remove_v2(uuid,uuid,text,text,integer,boolean),public.ai_gallery_worker_complete_delete_v2(uuid,uuid,text,text,integer,text,uuid,text,boolean) TO service_role;
INSERT INTO public.media_generation_tasks VALUES('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
INSERT INTO ravdic_media_gallery_private.assets(user_id,task_id,result_index,kind,state,import_inflight) VALUES('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',0,'image','fetching',true);
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';t text:='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';k text:=a::text||'/'||t||'/0/'||repeat('a',64)||'.png';BEGIN
 BEGIN UPDATE ravdic_media_gallery_private.assets SET state='ready',import_inflight=false,object_key=k,object_sha=repeat('a',64),object_bytes=12,object_mime='image/png' WHERE user_id=a AND task_id=t;RAISE EXCEPTION 'false ready';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 INSERT INTO storage.objects VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa10','ai-studio-private-gallery',k,'v1','{"size":12,"mimetype":"image/png"}',NULL,false);
 UPDATE ravdic_media_gallery_private.assets SET state='ready',import_inflight=false,object_key=k,object_sha=repeat('a',64),object_bytes=12,object_mime='image/png' WHERE user_id=a AND task_id=t;
 IF NOT EXISTS(SELECT 1 FROM ravdic_media_gallery_private.assets WHERE task_id=t AND object_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa10' AND object_version='v1') THEN RAISE EXCEPTION 'identity missing';END IF;
END $f$;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;BEGIN
 r:=public.ai_gallery_worker_read_v2(a,s,'aal2','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',0);IF r->>'storageVersion'<>'v1' THEN RAISE EXCEPTION 'read binding %',r;END IF;
 BEGIN PERFORM public.ai_gallery_worker_read_v2(a,gen_random_uuid(),'aal2','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',0);RAISE EXCEPTION 'wrong session';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE storage.objects SET version='replaced' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa10';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;BEGIN
 r:=public.ai_gallery_worker_read_v2(a,s,'aal2','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',0);IF r IS NOT NULL THEN RAISE EXCEPTION 'replacement readable';END IF;
 BEGIN PERFORM public.ai_gallery_worker_remove_v2(a,s,'aal2','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',0,true);RAISE EXCEPTION 'replacement accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE storage.objects SET version='v1' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa10';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';t text:='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';k text:=a::text||'/'||t||'/0/'||repeat('a',64)||'.png';r jsonb;BEGIN
 r:=public.ai_gallery_worker_remove_v2(a,s,'aal2',t,0,true);IF r->>'state'<>'deleting' OR r->>'storageVersion'<>'v1' OR r->>'objectPresent'<>'true' THEN RAISE EXCEPTION 'cleanup binding %',r;END IF;
 BEGIN PERFORM public.ai_gallery_worker_complete_delete_v1(a,t,0,k,true);RAISE EXCEPTION 'v1 false absence bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_gallery_worker_complete_delete_v2(a,s,'aal2',t,0,k,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa10','v1',true);RAISE EXCEPTION 'v2 false absence bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
-- Isolated SQL fixture only; real object deletion must use Storage API, not metadata SQL.
DELETE FROM storage.objects WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa10';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';t text:='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';k text:=a::text||'/'||t||'/0/'||repeat('a',64)||'.png';BEGIN
 BEGIN PERFORM public.ai_gallery_worker_complete_delete_v2(a,s,'aal2',t,0,k,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa10','v1',false);RAISE EXCEPTION 'missing API proof';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF NOT public.ai_gallery_worker_complete_delete_v2(a,s,'aal2',t,0,k,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa10','v1',true) THEN RAISE EXCEPTION 'confirmed cleanup failed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF NOT EXISTS(SELECT 1 FROM ravdic_media_gallery_private.assets WHERE state='deleted' AND object_key IS NULL AND object_id IS NULL AND object_version IS NULL) THEN RAISE EXCEPTION 'tombstone leaked identity';END IF;
 RAISE NOTICE 'GALLERY_STORAGE_PROOF_SQL_PASS exact object metadata, wrong session/version denial, independent database absence and minimal tombstone';
END $f$;
