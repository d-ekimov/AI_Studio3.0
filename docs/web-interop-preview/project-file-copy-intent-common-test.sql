\set ON_ERROR_STOP on
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed01';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed02';b uuid:=current_setting('fixture.copy_batch')::uuid;i uuid:=current_setting('fixture.copy_item')::uuid;k text:=current_setting('fixture.copy_kind');r jsonb;BEGIN
 r:=public.ai_shared_project_file_copy_reserve_v1(a,s,'aal2',k,b,i,p,f,3,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent %',r;END IF;
 r:=public.ai_shared_project_file_copy_reserve_v1(a,s,'aal2',k,b,i,p,f,2,true);IF r->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale source %',r;END IF;
 r:=public.ai_shared_project_file_copy_reserve_v1(a,s,'aal2',k,b,i,p,f,3,true);IF r->>'state'<>'reserved' THEN RAISE EXCEPTION 'copy reserve %',r;END IF;
 r:=public.ai_shared_project_file_copy_reserve_v1(a,s,'aal2',k,b,i,p,gen_random_uuid(),3,true);IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed source %',r;END IF;
 r:=public.ai_shared_project_file_copy_reserve_v1(a,s,'aal2',k,b,i,p,f,3,true);IF r->>'state'<>'reserved' THEN RAISE EXCEPTION 'replay %',r;END IF;
 BEGIN
  IF k='chat' THEN PERFORM public.ai_shared_upload_claim_v2(a,s,'aal2',b,i);ELSE PERFORM public.multi_041_upload_claim_v2(a,s,'aal2',b,i);END IF;
  RAISE EXCEPTION 'generic raw claim bypass';
 EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_project_file_copy_inspect_v1(a,s,'aal2',k,b,i);IF r->>'state'<>'reserved' OR r->'source'->>'sha256'<>repeat('a',64) OR r->'destination'->>'sha256'<>repeat('a',64) THEN RAISE EXCEPTION 'copy inspection %',r;END IF;
 r:=public.ai_shared_project_file_copy_claim_v1(a,s,'aal2',k,b,i);IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'copy claim %',r;END IF;
 PERFORM set_config('fixture.copy_claim',r->>'claim',false);PERFORM set_config('fixture.copy_target',r->>'path',false);
 r:=public.ai_shared_project_file_copy_claim_v1(a,s,'aal2',k,b,i);IF r->>'state'<>'admitted' OR r?'path' THEN RAISE EXCEPTION 'duplicate write claim %',r;END IF;
END $f$;
RESET ROLE;
-- Synthetic Storage metadata for SQL state fixture only.
INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES(gen_random_uuid(),'chat-attachments',current_setting('fixture.copy_target'),'copy-dest-v1','{"size":12,"mimetype":"text/plain"}');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';b uuid:=current_setting('fixture.copy_batch')::uuid;i uuid:=current_setting('fixture.copy_item')::uuid;k text:=current_setting('fixture.copy_kind');cl uuid:=current_setting('fixture.copy_claim')::uuid;r jsonb;BEGIN
 BEGIN
  IF k='chat' THEN PERFORM public.ai_shared_upload_ack_v2(a,b,i,cl,'received',repeat('a',64));ELSE PERFORM public.multi_041_upload_ack_v2(a,b,i,cl,'received',repeat('a',64));END IF;
  RAISE EXCEPTION 'generic ack bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_project_file_copy_ack_v1(a,s,'aal2',k,b,i,cl,'received',repeat('b',64));IF r->>'state'<>'not_verified' THEN RAISE EXCEPTION 'wrong hash %',r;END IF;
 r:=public.ai_shared_project_file_copy_ack_v1(a,s,'aal2',k,b,i,cl,'received',repeat('a',64));IF r->>'state'<>'received' THEN RAISE EXCEPTION 'copy ack %',r;END IF;
 r:=public.ai_shared_project_file_copy_inspect_v1(a,s,'aal2',k,b,i);IF r->>'state'<>'received' OR r?'source' THEN RAISE EXCEPTION 'receipt %',r;END IF;
END $f$;
RESET ROLE;
-- Source removal fixture (actual lifecycle and API absence already tested in real Storage).
DELETE FROM storage.objects WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed03';
DELETE FROM ravdic_shared_route_private.project_files WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed02';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';b uuid:=current_setting('fixture.copy_batch')::uuid;i uuid:=current_setting('fixture.copy_item')::uuid;k text:=current_setting('fixture.copy_kind');r jsonb;BEGIN
 r:=public.ai_shared_project_file_copy_inspect_v1(a,s,'aal2',k,b,i);IF r->>'state'<>'received' THEN RAISE EXCEPTION 'source deletion erased independent copy %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ DECLARE k text:=current_setting('fixture.copy_kind');b uuid:=current_setting('fixture.copy_batch')::uuid;i uuid:=current_setting('fixture.copy_item')::uuid;BEGIN
 IF k='chat' THEN DELETE FROM ravdic_shared_route_private.upload_items WHERE batch_id=b AND item_id=i;ELSE DELETE FROM ravdic_shared_route_private.native_multi_items WHERE batch_id=b AND item_id=i;END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_file_copy_intents WHERE batch_id=b AND item_id=i) THEN RAISE EXCEPTION 'copy intent orphaned';END IF;
 RAISE NOTICE 'PROJECT_FILE_COPY_INTENT_PASS % exact source/destination, raw claim/ack fenced, SHA receipt, independent copy and cleanup',k;
END $f$;
