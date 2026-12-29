\set ON_ERROR_STOP on
\ir shared-native-multi-rich-history-test.sql
\ir shared-native-multi-rich-recovery-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';x jsonb;cursor uuid;BEGIN
 x:=public.multi_041_upload_for_branch_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa92');IF x->>'batch'<>current_setting('fixture.native_upload_batch') OR x->>'state'<>'ready' THEN RAISE EXCEPTION 'ready ticket recovery failed %',x;END IF;
 x:=public.multi_041_upload_prepare_v3(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab030','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab031','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab032','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab033','[{"name":"pending.txt","ext":"txt","mime":"text/plain","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]',ARRAY['gpt-6-sol','gemini-3-7-flash']);IF x->>'state'<>'prepared' THEN RAISE EXCEPTION 'new pending fixture %',x;END IF;
 x:=public.multi_041_pending_uploads_v2(a,NULL,1);IF jsonb_array_length(x->'rows')<>1 OR x->>'next_after' IS NULL OR x->'rows'->0->'items'->0?'path' THEN RAISE EXCEPTION 'pending list leak or missing cursor %',x;END IF;cursor:=(x->>'next_after')::uuid;
 x:=public.multi_041_pending_uploads_v2(a,cursor,1);IF jsonb_array_length(x->'rows')<>1 OR x->>'next_after' IS NOT NULL THEN RAISE EXCEPTION 'pending page wrong %',x;END IF;
 BEGIN PERFORM public.multi_041_pending_uploads_v2('22222222-2222-4222-8222-222222222222',NULL,20);RAISE EXCEPTION 'foreign pending list exposed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_rich_capabilities_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2');IF x->>'richAttachments'<>'true' OR x->>'richHistoryVersion'<>'1' THEN RAISE EXCEPTION 'rich capability mismatch %',x;END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET native_multi_upload_ready=false;
SET ROLE service_role;
DO $f$ DECLARE x jsonb;BEGIN x:=public.multi_041_rich_capabilities_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2');IF x->>'richAttachments'<>'false' OR x->>'richHistoryVersion'<>'1' OR x->>'nativeCleanupVersion'<>'1' THEN RAISE EXCEPTION 'kill switch hid history/cleanup %',x;END IF;END $f$;
RESET ROLE;
DO $f$ BEGIN RAISE NOTICE 'SHARED_NATIVE_MULTI_RICH_RECOVERY_PASS owner-only exact pending ticket across devices, bounded cursor, no paths, capability disabled preserves history and cleanup';END $f$;
