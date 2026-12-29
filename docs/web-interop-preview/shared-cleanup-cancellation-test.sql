\set ON_ERROR_STOP on
\ir shared-grounded-reconcile-test.sql
\ir shared-cleanup-cancellation-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';r jsonb;files jsonb:='[{"name":"first.pdf","ext":"pdf","mime":"application/pdf","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"name":"second.pdf","ext":"pdf","mime":"application/pdf","size":13,"sha256":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}]';BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','cleanup fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture create';END IF;
 r:=public.ai_shared_upload_prepare_v2(a,c,gen_random_uuid(),1,files);IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'fixture batch';END IF;
 PERFORM set_config('fixture.cleanup_batch',r->>'batch',false);PERFORM set_config('fixture.cleanup_item',r->'items'->0->>'item',false);
 r:=public.ai_shared_upload_for_chat_v2(a,c);IF r->>'batch'<>current_setting('fixture.cleanup_batch') THEN RAISE EXCEPTION 'other-device batch lookup';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:=current_setting('fixture.cleanup_batch')::uuid;i uuid:=current_setting('fixture.cleanup_item')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_claim_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',b,i);IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'claim';END IF;
 PERFORM set_config('fixture.cleanup_claim',r->>'claim',false);PERFORM set_config('fixture.cleanup_path',r->>'path',false);
END $f$;
INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES(gen_random_uuid(),'chat-attachments',current_setting('fixture.cleanup_path'),'v-clean','{"size":12,"mimetype":"application/pdf"}');
DO $f$ DECLARE r jsonb;BEGIN r:=public.ai_shared_upload_ack_v2('11111111-1111-4111-8111-111111111111',current_setting('fixture.cleanup_batch')::uuid,current_setting('fixture.cleanup_item')::uuid,current_setting('fixture.cleanup_claim')::uuid,'received',repeat('a',64));IF r->>'state'<>'received' THEN RAISE EXCEPTION 'ack';END IF;END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';b uuid:=current_setting('fixture.cleanup_batch')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_cancel_prepare_v2(a,b,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent';END IF;
 r:=public.ai_shared_upload_cancel_prepare_v2(a,b,true);IF r->>'state'<>'cancelling' THEN RAISE EXCEPTION 'cancel prepare: %',r;END IF;
 r:=public.ai_shared_delete_prepare_v2(a,c,gen_random_uuid(),2,true);IF r->>'state'<>'upload_pending' THEN RAISE EXCEPTION 'delete bypass';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:=current_setting('fixture.cleanup_batch')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_cleanup_plan_v2(a,b);IF jsonb_array_length(r->'paths')<>1 OR r->'paths'->0->>'path'<>current_setting('fixture.cleanup_path') THEN RAISE EXCEPTION 'wrong cleanup plan';END IF;
 r:=public.ai_shared_upload_cleanup_ack_v2(a,b,current_setting('fixture.cleanup_path'),true);IF r->>'state'<>'not_verified' THEN RAISE EXCEPTION 'unverified removal';END IF;
END $f$;
-- Fixture-only stand-in for verified Storage API.
DELETE FROM storage.objects WHERE name=current_setting('fixture.cleanup_path');
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:=current_setting('fixture.cleanup_batch')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_cleanup_ack_v2(a,b,current_setting('fixture.cleanup_path'),true);IF r->>'state'<>'gone' THEN RAISE EXCEPTION 'cleanup ack';END IF;
 r:=public.ai_shared_upload_cleanup_finalize_v2(a,b);IF r->>'state'<>'cancelled' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'cleanup finalize: %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';r jsonb;BEGIN
 r:=public.ai_shared_upload_prepare_v2(a,c,gen_random_uuid(),3,'[{"name":"unknown.pdf","ext":"pdf","mime":"application/pdf","size":4,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'second batch';END IF;
 PERFORM set_config('fixture.unknown_batch',r->>'batch',false);PERFORM set_config('fixture.unknown_item',r->'items'->0->>'item',false);
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:=current_setting('fixture.unknown_batch')::uuid;i uuid:=current_setting('fixture.unknown_item')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_claim_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',b,i);
 r:=public.ai_shared_upload_ack_v2(a,b,i,(r->>'claim')::uuid,'unknown');IF r->>'state'<>'unknown' THEN RAISE EXCEPTION 'unknown receipt';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE r jsonb;BEGIN r:=public.ai_shared_upload_cancel_prepare_v2('11111111-1111-4111-8111-111111111111',current_setting('fixture.unknown_batch')::uuid,true);IF r->>'state'<>'cleanup_pending' THEN RAISE EXCEPTION 'unknown upload treated absent';END IF;END $f$;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','cancel research fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'research chat';END IF;
 r:=public.ai_shared_research_prepare_v2(a,c,rq,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad04',1,'chatgpt','cancel fixture query','web',true);IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'research prepare';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';j public.research_jobs;r jsonb;BEGIN
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);j:=public.research_claim((r->>'researchId')::uuid);
 PERFORM set_config('fixture.cancel_call',public.research_begin_call(j.id,'search:0',1)::text,false);
 r:=public.ai_shared_research_cancel_v2(a,s,'aal2',c,rq,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'research consent';END IF;
 r:=public.ai_shared_research_cancel_v2(a,s,'aal2',c,rq,true);IF r->>'state'<>'cancellation_pending' THEN RAISE EXCEPTION 'active research forgotten';END IF;
END $f$;
UPDATE public.research_calls SET status='failed' WHERE id=current_setting('fixture.cancel_call')::uuid; -- fixture definite no further work
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;BEGIN
 r:=public.ai_shared_research_cancel_v2(a,s,'aal2',c,rq,true);IF r->>'state'<>'cancelled' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'reconciled cancellation failed: %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE batch_id=current_setting('fixture.cleanup_batch')::uuid) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_batches WHERE batch_id=current_setting('fixture.cleanup_batch')::uuid AND state='cancelled') THEN RAISE EXCEPTION 'cancelled upload metadata retained';END IF;
 RAISE NOTICE 'SHARED_CLEANUP_CANCELLATION_PASS exact partial files removed, unknown upload not presumed absent, research waits for paid receipt, cancelled prompt retained';
END $f$;
