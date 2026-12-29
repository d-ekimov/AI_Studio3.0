\set ON_ERROR_STOP on
\ir native-canonical-project-v4-test.sql
-- Finish only the existing synthetic pending research from the prerequisite fixture.
SET ROLE service_role;
DO $f$ DECLARE j public.research_jobs;BEGIN
 j:=public.research_claim(current_setting('fixture.native_file_research_job')::uuid);
 IF j.status<>'running' THEN RAISE EXCEPTION 'fixture prior job not running %',j.status;END IF;
 PERFORM public.research_finish_step(j.id,public.research_begin_call(j.id,'search:0',2),'{}','ready','fixture previous ready','[{"label":"S1","url":"https://prior-native-file.fixture.invalid","title":"fixture","content":"synthetic source","published_at":null,"fetched_at":"2026-12-29T12:00:00Z"}]',NULL,1);
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad11';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad12';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad13';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad14';x jsonb;BEGIN
 x:=public.ai_shared_workspace_apply_v2(a,2,gen_random_uuid(),jsonb_build_object('action','project_create','id',p,'patch',jsonb_build_object('name','Project with file','notes','PRIVATE_NATIVE_FILE_PROJECT')));IF x->>'state'<>'saved' OR x->>'revision'<>'3' THEN RAISE EXCEPTION 'fixture workspace create %',x;END IF;
 x:=public.multi_041_upload_prepare_v3(a,c,b,r,gen_random_uuid(),'[{"name":"project-file.txt","ext":"txt","mime":"text/plain","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]',ARRAY['gpt-6-sol','gemini-3-7-flash']);
 IF x->>'state'<>'prepared' THEN RAISE EXCEPTION 'fixture upload %',x;END IF;
 PERFORM set_config('fixture.native_project_batch',x->>'batch',false);PERFORM set_config('fixture.native_project_item',x->'items'->0->>'item',false);
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad11';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad12';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad13';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad14';batch uuid:=current_setting('fixture.native_project_batch')::uuid;item uuid:=current_setting('fixture.native_project_item')::uuid;plan jsonb:=current_setting('fixture.native_research_plan')::jsonb||jsonb_build_object('prompt','typed project research');x jsonb;BEGIN
 BEGIN PERFORM public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,3,plan,batch,'web',true);RAISE EXCEPTION 'unverified batch admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.multi_041_upload_claim_v2(a,s,'aal2',batch,item);IF x->>'state'<>'admitted' THEN RAISE EXCEPTION 'fixture claim %',x;END IF;
 PERFORM set_config('fixture.native_project_path',x->>'path',false);PERFORM set_config('fixture.native_project_claim',x->>'claim',false);
END $f$;
RESET ROLE;
INSERT INTO storage.objects(id,bucket_id,name,version,metadata)VALUES(gen_random_uuid(),'chat-attachments',current_setting('fixture.native_project_path'),'canonical-native-project-receipt','{"size":12,"mimetype":"text/plain"}');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad11';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad12';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad13';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad14';batch uuid:=current_setting('fixture.native_project_batch')::uuid;item uuid:=current_setting('fixture.native_project_item')::uuid;plan jsonb:=current_setting('fixture.native_research_plan')::jsonb||jsonb_build_object('prompt','typed project research');x jsonb;j public.research_jobs;job uuid;BEGIN
 x:=public.multi_041_upload_ack_v2(a,batch,item,current_setting('fixture.native_project_claim')::uuid,'received',repeat('a',64));IF x->>'state'<>'received' THEN RAISE EXCEPTION 'receipt %',x;END IF;
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,3,plan,batch,'web',true);IF x->>'state'<>'created' OR x->>'researchStatus'<>'queued' THEN RAISE EXCEPTION 'native project file research failed %',x;END IF;
 job:=(x->>'researchId')::uuid;PERFORM set_config('fixture.native_project_job',job::text,false);
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,3,plan,batch,'web',true);IF x->>'state'<>'replayed' OR x->>'researchId'<>job::text THEN RAISE EXCEPTION 'replay %',x;END IF;
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,3,plan,gen_random_uuid(),'web',true);IF x->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed batch accepted';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_041_restore_project_v4(a,s,'aal2',c,b,NULL,20) WHERE role='user' AND content='typed project research' AND research_job_id=job AND attachments->0->>'path'=current_setting('fixture.native_project_path') AND project_context->'project'->>'notes'='PRIVATE_NATIVE_FILE_PROJECT') THEN RAISE EXCEPTION 'restored combined context missing';END IF;
 j:=public.research_claim(job);IF j.query<>'typed project research' OR j.status<>'running' THEN RAISE EXCEPTION 'private project leaked or worker unavailable';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_project_intents) OR (SELECT count(*) FROM public.research_calls WHERE job_id=current_setting('fixture.native_project_job')::uuid AND step_key='reservation')<>1 OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches WHERE batch_id=current_setting('fixture.native_project_batch')::uuid AND state='consumed') THEN RAISE EXCEPTION 'combined atomic identity';END IF;
END $f$;
-- Existing plain project chat deletion cascades project bindings without touching new chat.
UPDATE public.multi_rounds SET status='stopped' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad06';
SET ROLE service_role;
DO $f$ DECLARE n int;BEGIN
 n:=public.multi_041_delete('11111111-1111-4111-8111-111111111111',ARRAY['aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03'::uuid]);IF n<>1 THEN RAISE EXCEPTION 'plain project chat delete %',n;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_project_bindings WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03') OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_project_bindings WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad12') THEN RAISE EXCEPTION 'project chat cleanup leakage';END IF;
 RAISE NOTICE 'NATIVE_PROJECT_FILE_RESEARCH_PASS actual verified batch + frozen canonical project, exactly one typed search, replay, plain linked chat cascade';
END $f$;
