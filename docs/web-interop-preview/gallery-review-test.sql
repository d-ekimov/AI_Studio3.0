\set ON_ERROR_STOP on
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='ravdic_media_gallery_private' AND table_name='control' AND column_name IN('sync_read_ready','sync_write_ready')) OR (SELECT mode FROM ravdic_media_gallery_private.control)<>'pilot' THEN RAISE EXCEPTION 'gallery rollback or old mode drift';END IF;
END $f$;
\ir gallery-review-install-fixture.sql
DO $f$ BEGIN
 IF (SELECT mode FROM ravdic_media_gallery_private.control)<>'pilot' OR EXISTS(SELECT 1 FROM ravdic_media_gallery_private.control WHERE sync_read_ready OR sync_write_ready)
 OR NOT has_function_privilege('authenticated','public.ai_gallery_list_v1(uuid,int,timestamptz,text,int)','execute') OR NOT has_function_privilege('service_role','public.ai_gallery_worker_read_v1(uuid,uuid,text,text,int)','execute')
 OR has_function_privilege('authenticated','public.ai_gallery_sync_capability_v2(uuid)','execute') THEN RAISE EXCEPTION 'old gallery mode or ACL changed';END IF;
END $f$;
SELECT 'GALLERY_REVIEW_ROLLBACK_OLD_MODE_AND_CLOSED_V2_PASS';
-- Local-only grants for the separate real Auth/Storage rehearsal.
GRANT EXECUTE ON FUNCTION public.ai_gallery_sync_capability_v2(uuid),public.ai_gallery_list_v2(uuid,integer,timestamptz,text,integer),public.ai_gallery_eligible_v2(uuid,integer,timestamptz,text,integer),public.ai_gallery_archive_status_v2(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_gallery_worker_begin_v2(uuid,uuid,text,text,integer,uuid),public.ai_gallery_worker_prepare_v2(uuid,uuid,text,text,integer,uuid,text,text,text,bigint,text),public.ai_gallery_worker_inspect_import_v2(uuid,uuid,text,text,integer),public.ai_gallery_worker_finish_import_v2(uuid,uuid,text,text,integer,uuid,text,text,text,bigint,text),public.ai_gallery_worker_abandon_v2(uuid,uuid,text,text,integer,uuid),public.ai_gallery_worker_read_v3(uuid,uuid,text,text,integer),public.ai_gallery_worker_claim_delete_v2(uuid,uuid,text,text,integer,boolean,uuid),public.ai_gallery_worker_finish_delete_v2(uuid,uuid,text,text,integer,text,uuid,text,uuid,boolean) TO service_role;
NOTIFY pgrst,'reload schema';
