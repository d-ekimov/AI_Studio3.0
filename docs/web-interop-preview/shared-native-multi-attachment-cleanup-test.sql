\set ON_ERROR_STOP on
\ir shared-native-multi-attachment-bind-test.sql
-- Actual native delete source is taken from the public 041 draft and existing bridge patch.
\i /tmp/ravdic-native-delete-fixture.sql
REVOKE ALL ON FUNCTION public.multi_041_delete(uuid,uuid[]) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.multi_041_delete(uuid,uuid[]) TO service_role;
CREATE FUNCTION ravdic_shared_route_private.is_sealed(p_owner uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$ SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.pilot_accounts WHERE user_id=p_owner) $f$;
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA storage TO authenticated,service_role;
GRANT SELECT,INSERT,UPDATE,DELETE ON storage.objects TO authenticated,service_role;
CREATE POLICY fixture_storage_owner ON storage.objects FOR ALL TO authenticated USING(bucket_id='chat-attachments' AND split_part(name,'/',1)=auth.uid()::text) WITH CHECK(bucket_id='chat-attachments' AND split_part(name,'/',1)=auth.uid()::text);
\ir shared-native-multi-attachment-cleanup-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab006';x jsonb;n bigint;BEGIN
 BEGIN INSERT INTO storage.objects(id,bucket_id,name,version,metadata)VALUES(gen_random_uuid(),'chat-attachments',a::text||'/multi/'||c::text||'/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab007.txt','rogue','{"size":12,"mimetype":"text/plain"}');RAISE EXCEPTION 'native direct write allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 UPDATE storage.objects SET version='rogue' WHERE name=current_setting('fixture.bind_path');GET DIAGNOSTICS n=ROW_COUNT;IF n<>0 THEN RAISE EXCEPTION 'native direct update allowed';END IF;
 DELETE FROM storage.objects WHERE name=current_setting('fixture.bind_path');GET DIAGNOSTICS n=ROW_COUNT;IF n<>0 THEN RAISE EXCEPTION 'native direct delete allowed';END IF;
 INSERT INTO storage.objects(id,bucket_id,name,version,metadata)VALUES(gen_random_uuid(),'chat-attachments',a::text||'/multi/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab008.txt','legacy-unrelated','{"size":12,"mimetype":"text/plain"}');
 x:=public.multi_041_cleanup_prepare_v2(a,c,NULL,rq,'chat',false);IF x->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent bypass';END IF;
 x:=public.multi_041_cleanup_prepare_v2(a,c,NULL,rq,'chat',true);IF x->>'state'<>'round_pending' THEN RAISE EXCEPTION 'claimed round deletion allowed: %',x;END IF;
END $f$;
RESET ROLE;
-- Simulate owner's confirmed stop on known uncharged preparing attempt; no unknown settlement erased.
UPDATE public.multi_rounds SET status='stopped',attempt_id=NULL,steps='[{"status":"stopped"}]' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab003';
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab006';x jsonb;BEGIN
 x:=public.multi_041_cleanup_prepare_v2(a,c,NULL,rq,'chat',true);IF x->>'state'<>'deleting' THEN RAISE EXCEPTION 'chat cleanup prepare failed: %',x;END IF;
 PERFORM set_config('fixture.native_cleanup_ticket',x->>'ticket',false);
 x:=public.multi_041_cleanup_prepare_v2(a,c,NULL,rq,'chat',true);IF x->>'ticket'<>current_setting('fixture.native_cleanup_ticket') THEN RAISE EXCEPTION 'cleanup replay duplicated';END IF;
 x:=public.multi_041_cleanup_for_chat_v2(a,c);IF x->>'ticket'<>current_setting('fixture.native_cleanup_ticket') THEN RAISE EXCEPTION 'reconnect ticket missing';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab003';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';tk uuid:=current_setting('fixture.native_cleanup_ticket')::uuid;p text:=current_setting('fixture.bind_path');x jsonb;BEGIN
 IF NOT public.multi_041_cleanup_authorize_v2(a,s,'aal2',tk) THEN RAISE EXCEPTION 'ticket authorization failed';END IF;
 BEGIN UPDATE public.multi_rounds SET status='ready' WHERE id=r;RAISE EXCEPTION 'frozen round resumed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN DELETE FROM public.multi_memory_chats WHERE id=c;RAISE EXCEPTION 'direct orphan delete allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.multi_041_cleanup_plan_v2(a,tk);IF x->>'state'<>'deleting' OR x->'paths'->0->>'path'<>p OR x->'paths'->0->>'state'<>'present' OR jsonb_array_length(x->'paths')<>1 THEN RAISE EXCEPTION 'cleanup plan mismatch %',x;END IF;
 x:=public.multi_041_cleanup_ack_v2(a,tk,p,true);IF x->>'state'<>'not_verified' THEN RAISE EXCEPTION 'false absence acknowledged';END IF;
 x:=public.multi_041_cleanup_finalize_v2(a,tk);IF x->>'state'<>'deleting' THEN RAISE EXCEPTION 'early finalization';END IF;
END $f$;
RESET ROLE;
-- Fixture-only simulation of a successful Storage API removal (never route production to SQL DELETE storage.objects).
DELETE FROM storage.objects WHERE name=current_setting('fixture.bind_path');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';tk uuid:=current_setting('fixture.native_cleanup_ticket')::uuid;x jsonb;BEGIN
 x:=public.multi_041_cleanup_ack_v2(a,tk,current_setting('fixture.bind_path'),true);IF x->>'state'<>'gone' THEN RAISE EXCEPTION 'absence not acknowledged %',x;END IF;
 x:=public.multi_041_cleanup_finalize_v2(a,tk);IF x->>'state'<>'deleted' THEN RAISE EXCEPTION 'chat finalization failed %',x;END IF;
 x:=public.multi_041_cleanup_finalize_v2(a,tk);IF x->>'state'<>'deleted' THEN RAISE EXCEPTION 'cleanup finalization replay';END IF;
END $f$;
RESET ROLE;
DO $f$ DECLARE c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';BEGIN
 IF EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=c) OR EXISTS(SELECT 1 FROM public.multi_memory_messages WHERE chat_id=c) OR EXISTS(SELECT 1 FROM public.multi_rounds WHERE chat_id=c) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_attachments WHERE chat_id=c) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items WHERE path=current_setting('fixture.bind_path')) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_cleanup_objects WHERE ticket=current_setting('fixture.native_cleanup_ticket')::uuid) OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE version='legacy-unrelated') THEN RAISE EXCEPTION 'chat/data cleanup or unrelated file failure';END IF;
END $f$;
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN INSERT INTO public.multi_ai_chats VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001','11111111-1111-4111-8111-111111111111','stale',ARRAY['chatgpt','gemini'],true,now(),now());RAISE EXCEPTION 'legacy resurrection allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ BEGIN
 BEGIN PERFORM public.multi_041_create('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001',gen_random_uuid(),gen_random_uuid(),current_setting('fixture.bind_plan')::jsonb);RAISE EXCEPTION 'native resurrection allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
-- A previously ready prospective upload (no native chat yet) is independently cancellable.
SET ROLE authenticated;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_cleanup_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91',current_setting('fixture.native_upload_batch')::uuid,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab009','batch',true);
 IF x->>'state'<>'deleting' THEN RAISE EXCEPTION 'prospective batch cleanup failed %',x;END IF;
 PERFORM set_config('fixture.native_batch_cleanup_ticket',x->>'ticket',false);
END $f$;
RESET ROLE;
DELETE FROM storage.objects WHERE name=current_setting('fixture.native_upload_path');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';tk uuid:=current_setting('fixture.native_batch_cleanup_ticket')::uuid;x jsonb;BEGIN
 x:=public.multi_041_cleanup_ack_v2(a,tk,current_setting('fixture.native_upload_path'),true);IF x->>'state'<>'gone' THEN RAISE EXCEPTION 'batch absence failed %',x;END IF;
 x:=public.multi_041_cleanup_finalize_v2(a,tk);IF x->>'state'<>'deleted' THEN RAISE EXCEPTION 'batch finalize failed %',x;END IF;
END $f$;
RESET ROLE;
-- An ambiguous upload must be reconciled, never treated as absent just because the user requests deletion.
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab010';x jsonb;BEGIN
 x:=public.multi_041_upload_prepare_v3(a,c,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab011','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab012','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab013','[{"name":"pending.txt","ext":"txt","mime":"text/plain","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]',ARRAY['gpt-6-sol','gemini-3-7-flash']);
 IF x->>'state'<>'prepared' THEN RAISE EXCEPTION 'fixture prepare ambiguous %',x;END IF;
 PERFORM set_config('fixture.unknown_batch',x->>'batch',false);PERFORM set_config('fixture.unknown_item',x->'items'->0->>'item',false);
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:=current_setting('fixture.unknown_batch')::uuid;i uuid:=current_setting('fixture.unknown_item')::uuid;x jsonb;BEGIN
 x:=public.multi_041_upload_claim_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',b,i);IF x->>'state'<>'admitted' THEN RAISE EXCEPTION 'ambiguous claim failed';END IF;
 x:=public.multi_041_upload_ack_v2(a,b,i,(x->>'claim')::uuid,'unknown');IF x->>'state'<>'unknown' THEN RAISE EXCEPTION 'unknown receipt failed';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE x jsonb;BEGIN x:=public.multi_041_cleanup_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab010',current_setting('fixture.unknown_batch')::uuid,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab014','batch',true);IF x->>'state'<>'cleanup_pending' THEN RAISE EXCEPTION 'ambiguous upload cleanup admitted';END IF;END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_items WHERE batch_id=current_setting('fixture.native_upload_batch')::uuid) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE batch_id=current_setting('fixture.native_upload_batch')::uuid AND state='cancelled') THEN RAISE EXCEPTION 'batch metadata not cleaned';END IF;
 RAISE NOTICE 'SHARED_NATIVE_MULTI_CLEANUP_PASS exact user consent, no unknown/active round delete, direct native Storage mutation blocked, actual delete source after acknowledged absence, batch cancel, unrelated legacy retained, no resurrection';
END $f$;
