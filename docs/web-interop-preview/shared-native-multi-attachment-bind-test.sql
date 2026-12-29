\set ON_ERROR_STOP on
\ir shared-native-multi-upload-ticket-test.sql
-- Extend the disposable native schema to the actual installed create function's column shape.
ALTER TABLE public.multi_rounds ADD COLUMN previous jsonb NOT NULL DEFAULT '[]',ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),ALTER COLUMN status SET DEFAULT 'ready';
CREATE FUNCTION public.multi_041_init(p_round uuid,p_user uuid) RETURNS public.multi_rounds LANGUAGE sql SET search_path='' AS $f$ SELECT r FROM public.multi_rounds r WHERE r.id=p_round AND r.user_id=p_user $f$;
GRANT EXECUTE ON FUNCTION public.multi_041_init(uuid,uuid) TO service_role;
-- Generated from the public repository's real 041 create routine and its established legacy bridge patch.
\i /tmp/ravdic-native-create-fixture.sql
REVOKE ALL ON FUNCTION public.multi_041_create(uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.multi_041_create(uuid,uuid,uuid,uuid,jsonb) TO service_role;
\ir shared-native-multi-attachment-bind-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab002';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab003';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab004';f jsonb:='[{"name":"fixture.txt","ext":"txt","mime":"text/plain","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';x jsonb;BEGIN
 BEGIN PERFORM public.multi_041_upload_prepare_v2(a,c,b,r,rq,f);RAISE EXCEPTION 'unbound old upload route exposed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.multi_041_upload_prepare_v3(a,c,b,r,rq,f,ARRAY['gpt-6-sol','grok-4-6']);IF x->>'state'<>'model_unavailable' THEN RAISE EXCEPTION 'unsupported alias upload';END IF;
 x:=public.multi_041_upload_prepare_v3(a,c,b,r,rq,f,ARRAY['gpt-6-sol','gemini-3-7-flash']);IF x->>'state'<>'prepared' OR x->'modelIds'<>jsonb_build_array('gpt-6-sol','gemini-3-7-flash') THEN RAISE EXCEPTION 'model bound upload not prepared %',x;END IF;
 PERFORM set_config('fixture.bind_batch',x->>'batch',false);PERFORM set_config('fixture.bind_item',x->'items'->0->>'item',false);
 x:=public.multi_041_upload_prepare_v3(a,c,b,r,rq,f,ARRAY['gemini-3-7-flash','gpt-6-sol']);IF x->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'model order changed replay';END IF;
 x:=public.multi_041_upload_prepare_v3(a,c,b,r,rq,f,ARRAY['gpt-6-sol','gemini-3-7-flash']);IF x->>'batch'<>current_setting('fixture.bind_batch') THEN RAISE EXCEPTION 'duplicate batch';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab002';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab003';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';batch uuid:=current_setting('fixture.bind_batch')::uuid;item uuid:=current_setting('fixture.bind_item')::uuid;p jsonb:='{"historyMode":"standard","participants":[{"modelId":"gpt-6-sol","name":"GPT"},{"modelId":"gemini-3-7-flash","name":"Gemini"}],"prompt":"file question","sharePreviousRounds":true,"discussionMode":"independent"}';x jsonb;BEGIN
 PERFORM set_config('fixture.bind_plan',p::text,false);
 BEGIN PERFORM public.multi_041_create(a,c,b,r,p);RAISE EXCEPTION 'plain round bypassed pending batch';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_create_with_attachments_v2(a,s,'aal2',c,b,r,batch,p);RAISE EXCEPTION 'unverified batch bound';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.multi_041_upload_claim_v2(a,s,'aal2',batch,item);IF x->>'state'<>'admitted' THEN RAISE EXCEPTION 'claim failed %',x;END IF;
 PERFORM set_config('fixture.bind_path',x->>'path',false);PERFORM set_config('fixture.bind_claim',x->>'claim',false);
END $f$;
RESET ROLE;
-- Synthetic Storage metadata, independently verified byte worker covered in its actual transport test.
INSERT INTO storage.objects(id,bucket_id,name,version,metadata)VALUES(gen_random_uuid(),'chat-attachments',current_setting('fixture.bind_path'),'verified-bind-version','{"size":12,"mimetype":"text/plain"}');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab002';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab003';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';batch uuid:=current_setting('fixture.bind_batch')::uuid;item uuid:=current_setting('fixture.bind_item')::uuid;cl uuid:=current_setting('fixture.bind_claim')::uuid;p jsonb:=current_setting('fixture.bind_plan')::jsonb;x jsonb;id uuid;BEGIN
 x:=public.multi_041_upload_ack_v2(a,batch,item,cl,'received',repeat('a',64));IF x->>'state'<>'received' THEN RAISE EXCEPTION 'ready receipt failed %',x;END IF;
 BEGIN PERFORM public.multi_041_create(a,c,b,r,p||jsonb_build_object('attachments','[]'::jsonb));RAISE EXCEPTION 'direct rich create bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_create_with_attachments_v2(a,s,'aal2',c,b,r,batch,p||jsonb_build_object('attachments','[]'::jsonb));RAISE EXCEPTION 'client supplied descriptors admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 id:=public.multi_041_create_with_attachments_v2(a,s,'aal2',c,b,r,batch,p);IF id<>r THEN RAISE EXCEPTION 'bound round mismatch';END IF;
 id:=public.multi_041_create_with_attachments_v2(a,s,'aal2',c,b,r,batch,p);IF id<>r THEN RAISE EXCEPTION 'exact bind replay failed';END IF;
 BEGIN PERFORM public.multi_041_create_with_attachments_v2(a,s,'aal2',c,b,r,batch,p||jsonb_build_object('prompt','changed prompt'));RAISE EXCEPTION 'changed replay admitted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'round_conflict' THEN RAISE;END IF;END;
 BEGIN UPDATE public.multi_rounds SET plan=plan-'attachments' WHERE public.multi_rounds.id=r;RAISE EXCEPTION 'rich plan mutable';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN UPDATE public.multi_memory_messages SET attachments='[]' WHERE round_id=r AND role='user';RAISE EXCEPTION 'rich message mutable';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN DELETE FROM public.multi_memory_chats WHERE public.multi_memory_chats.id=c;RAISE EXCEPTION 'rich chat orphan delete';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ DECLARE r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab003';m uuid;BEGIN
 IF (SELECT count(*) FROM public.multi_rounds WHERE id=r)<>1 OR (SELECT count(*) FROM public.multi_memory_messages WHERE round_id=r AND role='user')<>1 OR (SELECT count(*) FROM ravdic_shared_route_private.native_multi_attachments WHERE round_id=r)<>1 OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE round_id=r AND state='consumed') THEN RAISE EXCEPTION 'binding duplicated or lost';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_rounds rr JOIN public.multi_memory_messages mm ON mm.round_id=rr.id AND mm.role='user' JOIN ravdic_shared_route_private.native_multi_attachments f ON f.message_id=mm.id WHERE rr.id=r AND rr.plan->'attachments'=mm.attachments AND mm.attachments->0->>'path'=f.path AND f.sha256=repeat('a',64)) THEN RAISE EXCEPTION 'manifest not retained exactly';END IF;
END $f$;
-- The normal step engine creates a preparing attempt; this fixture sets that exact shape.
UPDATE public.multi_rounds SET status='claimed',attempt_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab005',step_cursor=0,steps='[{"status":"preparing"}]' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab003';
SET ROLE service_role;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_attachment_proof_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab002','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab003','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab005',current_setting('fixture.bind_path'),'fixture.txt','text/plain',12);
 IF x->>'state'<>'ready' OR x->>'sha256'<>repeat('a',64) THEN RAISE EXCEPTION 'bound proof failed %',x;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN RAISE NOTICE 'SHARED_NATIVE_MULTI_ATTACHMENT_BIND_PASS exact supported model order, verified batch consumed atomically with real public native create, one immutable user message/round/proof, no plain bypass or orphan delete';END $f$;
