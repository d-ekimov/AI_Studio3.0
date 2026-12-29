\set ON_ERROR_STOP on
\ir canonical-project-context-v3-test.sql
-- The preceding fixture deliberately left one real logical job running after
-- proving typed-query isolation. Complete only that synthetic fixture job.
SET ROLE service_role;
DO $f$ DECLARE j public.research_jobs;BEGIN
 SELECT * INTO STRICT j FROM public.research_jobs WHERE request_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf07';
 PERFORM public.research_finish_step(j.id,public.research_begin_call(j.id,'search:0',1),'{}','ready','fixture previous ready','[{"label":"S1","url":"https://previous-canonical.fixture.invalid","title":"fixture","content":"synthetic source","published_at":null,"fetched_at":"2026-12-29T12:00:00Z"}]',NULL,1);
END $f$;
RESET ROLE;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf20';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf21';r jsonb;BEGIN
 r:=public.ai_shared_workspace_apply_v2(a,2,gen_random_uuid(),jsonb_build_object('action','project_create','id',p,'patch',jsonb_build_object('name','Project with file','notes','PRIVATE_PROJECT_FILE_NOTE')));IF r->>'state'<>'saved' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'fixture project create %',r;END IF;
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','project file research','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture chat create';END IF;
 r:=public.ai_shared_upload_prepare_v2(a,c,gen_random_uuid(),1,'[{"name":"canonical-file.txt","ext":"txt","mime":"text/plain","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'fixture upload %',r;END IF;
 PERFORM set_config('fixture.canonical_project_batch',r->>'batch',false);PERFORM set_config('fixture.canonical_project_item',r->'items'->0->>'item',false);
 r:=public.ai_shared_project_turn_prepare_v3(a,c,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf22','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf23',2,'chatgpt','find typed sources',p,3,true,'web',(r->>'batch')::uuid);
 IF r->>'state'<>'upload_pending' THEN RAISE EXCEPTION 'unverified project file admitted %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';b uuid:=current_setting('fixture.canonical_project_batch')::uuid;i uuid:=current_setting('fixture.canonical_project_item')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_claim_v2(a,s,'aal2',b,i);IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'fixture claim %',r;END IF;
 PERFORM set_config('fixture.canonical_project_claim',r->>'claim',false);PERFORM set_config('fixture.canonical_project_path',r->>'path',false);
END $f$;
-- Disposable fixture Storage metadata; separate real local Storage test checks bytes.
INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES(gen_random_uuid(),'chat-attachments',current_setting('fixture.canonical_project_path'),'canonical-fixture-receipt','{"size":12,"mimetype":"text/plain"}');
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:=current_setting('fixture.canonical_project_batch')::uuid;i uuid:=current_setting('fixture.canonical_project_item')::uuid;cl uuid:=current_setting('fixture.canonical_project_claim')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_upload_ack_v2(a,b,i,cl,'received',repeat('a',64));IF r->>'state'<>'received' THEN RAISE EXCEPTION 'fixture receipt %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf20';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf21';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf22';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf23';b uuid:=current_setting('fixture.canonical_project_batch')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,2,'chatgpt','find typed sources',p,3,true,'web',b);
 IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'canonical combined failed %',r;END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,2,'chatgpt','find typed sources',p,3,true,'web',b);IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'canonical combined replay failed';END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,2,'chatgpt','find typed sources',p,3,true,'web',gen_random_uuid());IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed batch replay';END IF;
 r:=public.ai_shared_project_context_read_v3(a,c,ARRAY[m]);IF r->'cards'->0->'snapshot'->'project'->>'notes'<>'PRIVATE_PROJECT_FILE_NOTE' THEN RAISE EXCEPTION 'canonical card absent';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf20';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf22';r jsonb;j public.research_jobs;BEGIN
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);IF r->>'state'<>'queued' THEN RAISE EXCEPTION 'canonical combined start %',r;END IF;
 j:=public.research_claim((r->>'researchId')::uuid);IF j.query<>'find typed sources' THEN RAISE EXCEPTION 'project/file leaked into search';END IF;
 PERFORM public.research_finish_step(j.id,public.research_begin_call(j.id,'search:0',1),'{}','ready','fixture ready','[{"label":"S1","url":"https://canonical-project-file.fixture.invalid","title":"fixture","content":"synthetic source","published_at":null,"fetched_at":"2026-12-29T12:00:00Z"}]',NULL,1);
 r:=public.ai_shared_research_mark_ready_v2(a,s,'aal2',c,rq);IF r->>'state'<>'research_answer_pending' THEN RAISE EXCEPTION 'combined ready %',r;END IF;
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'admitted' OR r->'messages'->0->'attachments'->0->>'path'<>current_setting('fixture.canonical_project_path') OR position('PRIVATE_PROJECT_FILE_NOTE' IN (r->'messages'->0->>'content'))=0 THEN RAISE EXCEPTION 'model context omitted project or file %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf24';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf21';r jsonb;BEGIN
 r:=public.ai_shared_workspace_apply_v2(a,3,gen_random_uuid(),jsonb_build_object('action','project_patch','id',p,'patch',jsonb_build_object('description',repeat('a',8000),'notes',repeat('b',8000))));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'capacity fixture patch';END IF;
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','capacity fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'capacity fixture chat';END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,gen_random_uuid(),gen_random_uuid(),1,'chatgpt','typed',p,4,true);IF r->>'state'<>'capacity' THEN RAISE EXCEPTION 'oversize snapshot silently truncated %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM public.ai_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf24') THEN RAISE EXCEPTION 'oversize partial message';END IF;
 RAISE NOTICE 'CANONICAL_PROJECT_FILE_RESEARCH_PASS actual verified batch and frozen server project, typed search only, provider fixture reads exact file+project, oversized snapshot fails atomically';
END $f$;
