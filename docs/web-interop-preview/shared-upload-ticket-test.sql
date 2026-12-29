\set ON_ERROR_STOP on
\ir shared-rich-context-test.sql
\ir shared-upload-ticket-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab11';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','upload fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture create';END IF;
 BEGIN PERFORM public.ai_shared_upload_prepare_v2(a,c,gen_random_uuid(),1,'[]');RAISE EXCEPTION 'disabled upload permitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET upload_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab11';r jsonb;files jsonb:='[{"name":"fixture.pdf","ext":"pdf","mime":"application/pdf","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';BEGIN
 r:=public.ai_shared_upload_prepare_v2(a,c,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab12',1,files);IF r->>'state'<>'prepared' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'upload prepare failed: %',r;END IF;
 PERFORM set_config('fixture.upload_batch',r->>'batch',false);PERFORM set_config('fixture.upload_item',r->'items'->0->>'item',false);
 r:=public.ai_shared_upload_prepare_v2(a,c,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab12',1,files);IF r->>'batch'<>current_setting('fixture.upload_batch') THEN RAISE EXCEPTION 'batch replay duplicated';END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,gen_random_uuid(),gen_random_uuid(),2,'chatgpt','plain','long');IF r->>'state'<>'upload_pending' THEN RAISE EXCEPTION 'plain bypassed active upload';END IF;
 r:=public.ai_shared_delete_prepare_v2(a,c,gen_random_uuid(),2,true);IF r->>'state'<>'upload_pending' THEN RAISE EXCEPTION 'delete bypassed active upload';END IF;
 r:=public.ai_shared_turn_prepare_files_v2(a,c,gen_random_uuid(),gen_random_uuid(),2,'chatgpt','files',current_setting('fixture.upload_batch')::uuid);IF r->>'state'<>'upload_pending' THEN RAISE EXCEPTION 'unverified upload consumed';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';b uuid:=current_setting('fixture.upload_batch')::uuid;i uuid:=current_setting('fixture.upload_item')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_claim_v2(a,s,'aal2',b,i);IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'upload claim failed: %',r;END IF;
 PERFORM set_config('fixture.upload_claim',r->>'claim',false);PERFORM set_config('fixture.upload_path',r->>'path',false);
 r:=public.ai_shared_upload_claim_v2(a,s,'aal2',b,i);IF r->>'state'<>'claimed' THEN RAISE EXCEPTION 'duplicate upload claim';END IF;
 r:=public.ai_shared_upload_ack_v2(a,b,i,current_setting('fixture.upload_claim')::uuid,'received',repeat('a',64));IF r->>'state'<>'not_verified' THEN RAISE EXCEPTION 'metadata missing acknowledged';END IF;
END $f$;
-- Fixture-only insert simulates service API success. No actual storage bytes or production operation.
INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES(gen_random_uuid(),'chat-attachments',current_setting('fixture.upload_path'),'receipt-version','{"size":12,"mimetype":"application/pdf"}');
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:=current_setting('fixture.upload_batch')::uuid;i uuid:=current_setting('fixture.upload_item')::uuid;cl uuid:=current_setting('fixture.upload_claim')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_ack_v2(a,b,i,cl,'received',repeat('b',64));IF r->>'state'<>'not_verified' THEN RAISE EXCEPTION 'wrong SHA accepted';END IF;
 r:=public.ai_shared_upload_ack_v2(a,b,i,cl,'received',repeat('a',64));IF r->>'state'<>'received' THEN RAISE EXCEPTION 'verified upload not accepted';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab11';b uuid:=current_setting('fixture.upload_batch')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_status_v2(a,b);IF r->>'state'<>'ready' THEN RAISE EXCEPTION 'batch not ready';END IF;
 r:=public.ai_shared_upload_cancel_empty_v2(a,b,true);IF r->>'state'<>'cleanup_required' THEN RAISE EXCEPTION 'uploaded file abandoned';END IF;
 r:=public.ai_shared_turn_prepare_files_v2(a,c,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab13','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab14',2,'chatgpt','files',b);IF r->>'state'<>'prepared' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'attachment turn failed: %',r;END IF;
 r:=public.ai_shared_turn_prepare_files_v2(a,c,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab13','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab14',2,'chatgpt','files',b);IF r->>'state'<>'prepared' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'attachment replay duplicated';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab11';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab13';r jsonb;BEGIN
 r:=public.ai_shared_turn_claim_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',c,rq);
 IF r->>'state'<>'admitted' OR r->'messages'->0->'attachments'->0->>'path'<>current_setting('fixture.upload_path') OR r->>'responseLength'<>'long' THEN RAISE EXCEPTION 'verified attached context missing: %',r;END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,(r->>'claim')::uuid,'not_dispatched');IF r->>'state'<>'cancelled' OR r->>'revision'<>'4' THEN RAISE EXCEPTION 'fixture receipt not cancelled';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE r jsonb;BEGIN
 r:=public.ai_shared_delete_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab11',gen_random_uuid(),4,true);IF r->>'state'<>'deleting' OR r->>'objects'<>'1' THEN RAISE EXCEPTION 'consumed file not deletable';END IF;PERFORM set_config('fixture.upload_delete_ticket',r->>'ticket',false);
END $f$;
RESET ROLE;
-- Only synthetic storage API stand-in.
DELETE FROM storage.objects WHERE name=current_setting('fixture.upload_path');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';t uuid:=current_setting('fixture.upload_delete_ticket')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_delete_ack_v2(a,t,current_setting('fixture.upload_path'),true);IF r->>'state'<>'gone' THEN RAISE EXCEPTION 'uploaded path ack failed';END IF;
 r:=public.ai_shared_delete_finalize_v2(a,t);IF r->>'state'<>'deleted' THEN RAISE EXCEPTION 'upload cleanup failed: %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_batches WHERE batch_id=current_setting('fixture.upload_batch')::uuid) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE batch_id=current_setting('fixture.upload_batch')::uuid) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.retired_requests WHERE request_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab12') THEN RAISE EXCEPTION 'upload metadata retained or replay tombstone missing';END IF;
 RAISE NOTICE 'SHARED_UPLOAD_TICKET_PASS exact hash and metadata, one claim, no early dispatch/delete, one attached message, consumed upload erased by confirmed deletion';
END $f$;
