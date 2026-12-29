\set ON_ERROR_STOP on
\ir shared-combined-research-test.sql
\ir shared-project-research-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae01';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','project fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture create';END IF;
 BEGIN PERFORM public.ai_shared_project_research_prepare_v2(a,c,gen_random_uuid(),gen_random_uuid(),1,'chatgpt','find source','PRIVATE_PROJECT_MARKER','web',true,gen_random_uuid());RAISE EXCEPTION 'disabled project route allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_upload_prepare_v2(a,c,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae02',1,'[{"name":"only-file.txt","ext":"txt","mime":"text/plain","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'fixture upload prepare: %',r;END IF;
 PERFORM set_config('fixture.project_batch',r->>'batch',false);PERFORM set_config('fixture.project_item',r->'items'->0->>'item',false);
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET project_research_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae03';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae04';b uuid:=current_setting('fixture.project_batch')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,2,'chatgpt','find source','PRIVATE_PROJECT_MARKER','web',false,b);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent bypass';END IF;
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,2,'grok-4.6','find source','PRIVATE_PROJECT_MARKER','web',true,b);IF r->>'state'<>'invalid' THEN RAISE EXCEPTION 'unsupported model admitted';END IF;
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,2,'chatgpt','find source','PRIVATE_PROJECT_MARKER','web',true,b);IF r->>'state'<>'upload_pending' THEN RAISE EXCEPTION 'unverified files admitted: %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';b uuid:=current_setting('fixture.project_batch')::uuid;i uuid:=current_setting('fixture.project_item')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_claim_v2(a,s,'aal2',b,i);IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'upload claim failed: %',r;END IF;
 PERFORM set_config('fixture.project_upload_claim',r->>'claim',false);PERFORM set_config('fixture.project_path',r->>'path',false);
END $f$;
-- Fixture-only mock Storage metadata; separate real-storage test proves actual transport.
INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES(gen_random_uuid(),'chat-attachments',current_setting('fixture.project_path'),'receipt-version','{"size":12,"mimetype":"text/plain"}');
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:=current_setting('fixture.project_batch')::uuid;i uuid:=current_setting('fixture.project_item')::uuid;cl uuid:=current_setting('fixture.project_upload_claim')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_ack_v2(a,b,i,cl,'received',repeat('a',64));IF r->>'state'<>'received' THEN RAISE EXCEPTION 'fixture object not accepted';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae03';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae04';b uuid:=current_setting('fixture.project_batch')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,2,'chatgpt','find source','PRIVATE_PROJECT_MARKER','web',true,b);IF r->>'state'<>'research_pending' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'combined prepare failed: %',r;END IF;
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,2,'chatgpt','find source','PRIVATE_PROJECT_MARKER','web',true,b);IF r->>'state'<>'research_pending' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'combined replay failed';END IF;
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,2,'chatgpt','find source','DIFFERENT_PROJECT','web',true,b);IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed project replay';END IF;
 r:=public.ai_shared_research_prepare_files_v2(a,c,rq,m,2,'chatgpt','find source','web',true,b);IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'combined ordinary replay bypass';END IF;
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,2,'chatgpt','find source','PRIVATE_PROJECT_MARKER','deep',true,b);IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed mode replay';END IF;
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,2,'chatgpt','find source','PRIVATE_PROJECT_MARKER','web',true,gen_random_uuid());IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed batch replay';END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,rq,m,2,'chatgpt','find source','long');IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'plain replay bypass';END IF;
 r:=public.ai_shared_turn_prepare_files_v2(a,c,rq,m,2,'chatgpt','find source',b);IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'plain files replay bypass';END IF;
 r:=public.ai_shared_research_prepare_v2(a,c,rq,m,2,'chatgpt','find source','web',true);IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'plain research replay bypass';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae03';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;j public.research_jobs;BEGIN
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'plain dispatch before search';END IF;
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);IF r->>'state'<>'queued' THEN RAISE EXCEPTION 'combined start failed: %',r;END IF;PERFORM set_config('fixture.project_job',r->>'researchId',false);
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);IF r->>'researchId'<>current_setting('fixture.project_job') THEN RAISE EXCEPTION 'duplicate research';END IF;
 j:=public.research_claim(current_setting('fixture.project_job')::uuid);IF j.status<>'running' OR j.query<>'find source' THEN RAISE EXCEPTION 'typed query does not match';END IF;
 PERFORM public.research_finish_step(j.id,public.research_begin_call(j.id,'search:0',1),'{}','ready','fixture ready','[{"label":"S1","url":"https://project.fixture.invalid","title":"fixture","content":"synthetic source","published_at":null,"fetched_at":"2026-12-29T12:00:00Z"}]',NULL,1);
 r:=public.ai_shared_research_mark_ready_v2(a,s,'aal2',c,rq);IF r->>'state'<>'research_answer_pending' OR r->>'revision'<>'4' THEN RAISE EXCEPTION 'combined ready failed: %',r;END IF;
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'admitted' OR r->>'researchId'<>j.id::text OR r->'messages'->0->'attachments'->0->>'path'<>current_setting('fixture.project_path') OR r->'messages'->0->>'content'<>E'find source\n\n[AI_STUDIO_PROJECT_V1]\nPRIVATE_PROJECT_MARKER' THEN RAISE EXCEPTION 'combined claim failed: %',r;END IF;PERFORM set_config('fixture.project_claim',r->>'claim',false);
 r:=public.research_answer_claim(j.id,rq,'chatgpt');IF r->>'claimed'<>'true' THEN RAISE EXCEPTION 'combined receipt not claimed';END IF;PERFORM set_config('fixture.project_receipt',r->>'id',false);
 r:=public.ai_shared_turn_settle_v2(a,c,rq,current_setting('fixture.project_claim')::uuid,'answered','fake');IF r->>'state'<>'research_answer_pending' THEN RAISE EXCEPTION 'plain answer bypass';END IF;
END $f$;
UPDATE public.research_calls SET status='succeeded',result=jsonb_build_object('content','verified project answer','model','chatgpt','research_job_id',current_setting('fixture.project_job'),'citations',jsonb_build_array(jsonb_build_object('source_id',(SELECT id FROM public.research_sources WHERE job_id=current_setting('fixture.project_job')::uuid LIMIT 1),'label','S1','url','https://combined.fixture.invalid','quote','synthetic'))) WHERE id=current_setting('fixture.project_receipt')::uuid;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae03';cl uuid:=current_setting('fixture.project_claim')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_research_answer_settle_v2(a,c,rq,cl);IF r->>'state'<>'settled' OR r->>'revision'<>'5' THEN RAISE EXCEPTION 'combined answer not settled: %',r;END IF;
 r:=public.ai_shared_research_answer_settle_v2(a,c,rq,cl);IF r->>'state'<>'settled' OR r->>'revision'<>'5' THEN RAISE EXCEPTION 'combined answer replay failed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM public.ai_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae01')<>2 OR NOT EXISTS(SELECT 1 FROM public.ai_messages WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae04' AND attachments->0->>'path'=current_setting('fixture.project_path') AND research_job_id=current_setting('fixture.project_job')::uuid) OR NOT EXISTS(SELECT 1 FROM public.ai_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae01' AND content='verified project answer' AND citations->0->>'label'='S1') OR (SELECT count(*) FROM public.research_calls WHERE job_id=current_setting('fixture.project_job')::uuid AND step_key='reservation')<>1 OR (SELECT count(*) FROM public.research_calls WHERE job_id=current_setting('fixture.project_job')::uuid AND step_key LIKE 'answer:%')<>1 THEN RAISE EXCEPTION 'combined exact rows or receipt missing';END IF;
 RAISE NOTICE 'SHARED_PROJECT_FILE_RESEARCH_PASS one verified file batch, one research query, one exact answer, citations and attachments retain, distinct replay class, no early dispatch';
END $f$;

-- No file: same privacy boundary, no unnecessary upload or second project snapshot.
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae10';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae11';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae12';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','project-only fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'project create';END IF;
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,1,'chatgpt','typed query only','PRIVATE_ONLY_PROJECT','web',true,NULL);IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'project-only prepare: %',r;END IF;
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,1,'chatgpt','typed query only','PRIVATE_ONLY_PROJECT','web',true,NULL);IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'project-only replay';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae10';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaae11';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;j public.research_jobs;BEGIN
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);IF r->>'state'<>'queued' THEN RAISE EXCEPTION 'project-only start: %',r;END IF;
 j:=public.research_claim((r->>'researchId')::uuid);IF j.query<>'typed query only' OR j.query LIKE '%PRIVATE_ONLY_PROJECT%' THEN RAISE EXCEPTION 'project bytes leaked into search';END IF;
 PERFORM public.research_finish_step(j.id,public.research_begin_call(j.id,'search:0',1),'{}','ready','fixture ready','[{"label":"S1","url":"https://project-only.fixture.invalid","title":"fixture","content":"synthetic source","published_at":null,"fetched_at":"2026-12-29T12:00:00Z"}]',NULL,1);
 r:=public.ai_shared_research_mark_ready_v2(a,s,'aal2',c,rq);IF r->>'state'<>'research_answer_pending' THEN RAISE EXCEPTION 'project-only ready';END IF;
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'admitted' OR r->'messages'->0->>'content'<>E'typed query only\n\n[AI_STUDIO_PROJECT_V1]\nPRIVATE_ONLY_PROJECT' THEN RAISE EXCEPTION 'private project snapshot missing: %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN RAISE NOTICE 'SHARED_PRIVATE_PROJECT_QUERY_PASS search only typed query, selected private snapshot retained only in final model context, with and without files';END $f$;
