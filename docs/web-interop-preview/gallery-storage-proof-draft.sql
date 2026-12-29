-- Isolated candidate: exact private gallery Storage identity and independent absence proof.
-- Existing gallery worker validates source content; this adds defense in depth at registry boundary.
BEGIN;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_media_gallery_private.assets WHERE object_key IS NOT NULL) THEN
  RAISE EXCEPTION 'Existing gallery objects must be verified byte-for-byte before identity migration';
 END IF;
END $f$;
ALTER TABLE ravdic_media_gallery_private.assets ADD COLUMN object_id uuid,ADD COLUMN object_version text;

CREATE FUNCTION ravdic_media_gallery_private.gallery_bucket_proven() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM storage.buckets b WHERE b.id='ai-studio-private-gallery' AND b.public IS FALSE AND b.file_size_limit>=48000000
 AND ((to_jsonb(b)?'versioning_status' AND to_jsonb(b)->>'versioning_status'='DISABLED') OR (NOT(to_jsonb(b)?'versioning_status') AND to_regclass('storage.object_versions') IS NULL)))
$f$;
CREATE FUNCTION ravdic_media_gallery_private.gallery_asset_storage_fence() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE obj storage.objects%ROWTYPE;prefix text;old_key text;old_id uuid;old_version text;BEGIN
 IF TG_OP='UPDATE' THEN old_key:=OLD.object_key;old_id:=OLD.object_id;old_version:=OLD.object_version;END IF;
 IF NEW.object_key IS NULL AND NEW.state<>'deleted' THEN
  IF old_key IS NOT NULL THEN RAISE EXCEPTION 'gallery object identity cannot disappear' USING ERRCODE='42501';END IF;
  NEW.object_id:=NULL;NEW.object_version:=NULL;RETURN NEW;
 END IF;
 IF NOT ravdic_media_gallery_private.gallery_bucket_proven() THEN RAISE EXCEPTION 'gallery bucket unavailable' USING ERRCODE='42501';END IF;
 prefix:=NEW.user_id::text||'/'||NEW.task_id||'/'||NEW.result_index::text||'/';
 IF NEW.state='deleted' THEN
  IF NEW.object_key IS NOT NULL OR EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='ai-studio-private-gallery' AND (starts_with(o.name,prefix) OR o.id=old_id)) THEN RAISE EXCEPTION 'gallery storage absence not confirmed' USING ERRCODE='42501';END IF;
  NEW.object_id:=NULL;NEW.object_version:=NULL;RETURN NEW;
 END IF;
 IF NEW.object_key IS DISTINCT FROM ravdic_media_gallery_private.expected_key(NEW.user_id,NEW.task_id,NEW.result_index,NEW.kind,NEW.object_sha,NEW.object_bytes,NEW.object_mime) OR old_key IS NOT NULL AND old_key IS DISTINCT FROM NEW.object_key THEN RAISE EXCEPTION 'gallery object identity changed' USING ERRCODE='42501';END IF;
 SELECT * INTO obj FROM storage.objects o WHERE o.bucket_id='ai-studio-private-gallery' AND o.name=NEW.object_key AND o.archived_at IS NULL AND NOT coalesce(o.is_delete_marker,false);
 IF NOT FOUND THEN
  IF NEW.state='deleting' AND old_id IS NOT NULL THEN NEW.object_id:=old_id;NEW.object_version:=old_version;RETURN NEW;END IF;
  RAISE EXCEPTION 'gallery object metadata missing' USING ERRCODE='42501';
 END IF;
 IF obj.version IS NULL OR obj.metadata->>'mimetype' IS DISTINCT FROM NEW.object_mime OR obj.metadata->>'size' IS DISTINCT FROM NEW.object_bytes::text OR old_id IS NOT NULL AND (obj.id IS DISTINCT FROM old_id OR obj.version IS DISTINCT FROM old_version) THEN RAISE EXCEPTION 'gallery object metadata mismatch' USING ERRCODE='42501';END IF;
 NEW.object_id:=obj.id;NEW.object_version:=obj.version;RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION ravdic_media_gallery_private.gallery_bucket_proven(),ravdic_media_gallery_private.gallery_asset_storage_fence() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER ravdic_gallery_asset_storage_fence BEFORE INSERT OR UPDATE ON ravdic_media_gallery_private.assets FOR EACH ROW EXECUTE FUNCTION ravdic_media_gallery_private.gallery_asset_storage_fence();

CREATE FUNCTION public.ai_gallery_worker_read_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r jsonb;a ravdic_media_gallery_private.assets%ROWTYPE;BEGIN
 IF NOT ravdic_media_gallery_private.gallery_bucket_proven() THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501';END IF;
 r:=public.ai_gallery_worker_read_v1(p_user,p_session,p_aal,p_task,p_index);
 IF r IS NULL THEN RETURN NULL;END IF;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index AND state='ready';
 IF NOT FOUND OR a.object_id IS NULL OR a.object_version IS NULL OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='ai-studio-private-gallery' AND o.id=a.object_id AND o.name=a.object_key AND o.version=a.object_version AND o.archived_at IS NULL AND NOT coalesce(o.is_delete_marker,false) AND o.metadata->>'size'=a.object_bytes::text AND o.metadata->>'mimetype'=a.object_mime) THEN RETURN NULL;END IF;
 RETURN r||jsonb_build_object('storageId',a.object_id,'storageVersion',a.object_version);
END $f$;
CREATE FUNCTION public.ai_gallery_worker_remove_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r jsonb;a ravdic_media_gallery_private.assets%ROWTYPE;BEGIN
 IF NOT ravdic_media_gallery_private.gallery_bucket_proven() THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501';END IF;
 r:=public.ai_gallery_worker_remove_v1(p_user,p_session,p_aal,p_task,p_index,p_confirmed);
 IF r->>'state'<>'deleting' THEN RETURN r;END IF;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index AND state='deleting';
 IF NOT FOUND THEN RAISE EXCEPTION 'Gallery removal unavailable' USING ERRCODE='42501';END IF;
 IF a.import_inflight OR a.object_key IS NOT NULL AND (a.object_id IS NULL OR a.object_version IS NULL) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 IF EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='ai-studio-private-gallery' AND o.name=a.object_key AND (o.id IS DISTINCT FROM a.object_id OR o.version IS DISTINCT FROM a.object_version)) THEN RETURN jsonb_build_object('state','review_required');END IF;
 RETURN r||jsonb_build_object('storageId',a.object_id,'storageVersion',a.object_version,'objectPresent',EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='ai-studio-private-gallery' AND o.name=a.object_key));
END $f$;
CREATE FUNCTION public.ai_gallery_worker_complete_delete_v2(p_user uuid,p_session uuid,p_aal text,p_task text,p_index integer,p_key text,p_storage_id uuid,p_storage_version text,p_confirm_absent boolean) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_media_gallery_private.assets%ROWTYPE;BEGIN
 IF ravdic_media_gallery_private.worker_session(p_user,p_session,p_aal) IS DISTINCT FROM true OR NOT ravdic_media_gallery_private.gallery_bucket_proven() THEN RAISE EXCEPTION 'Gallery unavailable' USING ERRCODE='42501';END IF;
 IF p_confirm_absent IS DISTINCT FROM true THEN RAISE EXCEPTION 'Gallery absence not proved' USING ERRCODE='42501';END IF;
 PERFORM 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_task FOR UPDATE;
 SELECT * INTO a FROM ravdic_media_gallery_private.assets WHERE user_id=p_user AND task_id=p_task AND result_index=p_index FOR UPDATE;
 IF NOT FOUND THEN RETURN false;END IF;IF a.state='deleted' THEN RETURN false;END IF;
 IF a.state<>'deleting' OR a.import_inflight OR a.object_key IS DISTINCT FROM p_key OR a.object_id IS DISTINCT FROM p_storage_id OR a.object_version IS DISTINCT FROM p_storage_version OR EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='ai-studio-private-gallery' AND (o.name=p_key OR o.id=p_storage_id)) THEN RAISE EXCEPTION 'Gallery absence not proved' USING ERRCODE='42501';END IF;
 RETURN public.ai_gallery_worker_complete_delete_v1(p_user,p_task,p_index,p_key,true);
END $f$;
REVOKE ALL ON FUNCTION public.ai_gallery_worker_read_v2(uuid,uuid,text,text,integer),public.ai_gallery_worker_remove_v2(uuid,uuid,text,text,integer,boolean),public.ai_gallery_worker_complete_delete_v2(uuid,uuid,text,text,integer,text,uuid,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
-- Future worker must re-download verified original bytes/hash and re-check exact binding before read.
-- A true absence requires a specific Storage API object-not-found + independent metadata check; no SQL Storage deletes.
ROLLBACK;
