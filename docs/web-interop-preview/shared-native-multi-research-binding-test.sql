\set ON_ERROR_STOP on
\ir shared-native-multi-rich-history-test.sql
-- Exact research job relation shape from public source and read-only production schema; synthetic rows only.
CREATE TABLE public.ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL);
ALTER TABLE public.research_jobs ADD COLUMN user_id uuid NOT NULL,ADD COLUMN chat_id uuid REFERENCES public.ai_chats(id) ON DELETE CASCADE,ADD COLUMN request_id uuid NOT NULL,ADD COLUMN query text NOT NULL,ADD COLUMN mode text NOT NULL,ADD COLUMN budget integer NOT NULL,ADD COLUMN spent integer NOT NULL DEFAULT 0,ADD COLUMN status text NOT NULL DEFAULT 'queued',ADD COLUMN lease_until timestamptz,ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),ADD COLUMN error text,ADD COLUMN work jsonb NOT NULL DEFAULT '{}',ADD COLUMN phase text,ADD COLUMN analysis text,ALTER COLUMN id SET DEFAULT gen_random_uuid(),ADD CONSTRAINT research_jobs_check1 CHECK(num_nonnulls(chat_id,multi_chat_id)=1),ADD UNIQUE(user_id,request_id);
CREATE TABLE public.research_calls(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),job_id uuid REFERENCES public.research_jobs(id) ON DELETE SET NULL,user_id uuid NOT NULL,step_key text NOT NULL,reserved integer NOT NULL,status text NOT NULL DEFAULT 'requested',actual numeric,result jsonb,usage jsonb,created_at timestamptz NOT NULL DEFAULT now(),finished_at timestamptz,UNIQUE(job_id,step_key));
CREATE TABLE public.research_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),job_id uuid REFERENCES public.research_jobs(id) ON DELETE CASCADE,message text);
CREATE TABLE public.research_sources(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),job_id uuid REFERENCES public.research_jobs(id) ON DELETE CASCADE,label text,url text,title text,content text,published_at text,fetched_at timestamptz);
\ir shared-native-multi-research-schema-candidate.sql
\i /tmp/ravdic-native-research-rpcs.sql
REVOKE ALL ON FUNCTION public.research_create(uuid,uuid,text,uuid,text,text),public.research_claim(uuid),public.research_begin_call(uuid,text,integer),public.research_finish_step(uuid,uuid,jsonb,text,text,jsonb,text,numeric),public.research_answer_claim(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.research_create(uuid,uuid,text,uuid,text,text),public.research_claim(uuid),public.research_begin_call(uuid,text,integer),public.research_finish_step(uuid,uuid,jsonb,text,text,jsonb,text,numeric),public.research_answer_claim(uuid,uuid,text) TO service_role;
\ir shared-native-multi-research-binding-candidate.sql
SELECT set_config('fixture.native_research_plan','{"historyMode":"standard","participants":[{"modelId":"gpt-6-sol","name":"GPT"},{"modelId":"gemini-3-7-flash","name":"Gemini"}],"prompt":"research question","sharePreviousRounds":true,"discussionMode":"independent"}',false);
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab051';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052';p jsonb:=current_setting('fixture.native_research_plan')::jsonb;BEGIN
 BEGIN PERFORM public.multi_041_create_research_v2(a,s,'aal2',c,b,r,NULL,p,'research question','web',true);RAISE EXCEPTION 'disabled native research created';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET native_multi_research_ready=true,native_multi_research_answers_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab051';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052';p jsonb:=current_setting('fixture.native_research_plan')::jsonb;x jsonb;j uuid;BEGIN
 BEGIN PERFORM public.multi_041_create_research_v2(a,s,'aal2',c,b,r,NULL,p,'research question','web',false);RAISE EXCEPTION 'missing consent allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_create_research_v2(a,s,'aal2',c,b,r,NULL,p,'different query','web',true);RAISE EXCEPTION 'query mismatch allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_create(a,c,b,r,p||jsonb_build_object('researchMode','web'));RAISE EXCEPTION 'direct research round bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.multi_041_create_research_v2(a,s,'aal2',c,b,r,NULL,p,'research question','web',true);IF x->>'roundId'<>r::text OR x->>'researchStatus'<>'queued' THEN RAISE EXCEPTION 'native research round failed %',x;END IF;
 j:=(x->>'researchId')::uuid;PERFORM set_config('fixture.native_research_job',j::text,false);
 x:=public.multi_041_create_research_v2(a,s,'aal2',c,b,r,NULL,p,'research question','web',true);IF x->>'researchId'<>j::text THEN RAISE EXCEPTION 'research create replay duplicated';END IF;
 x:=public.multi_041_research_status_v2(a,s,'aal2',r);IF x->>'researchStatus'<>'queued' THEN RAISE EXCEPTION 'research status unavailable';END IF;
 BEGIN UPDATE public.multi_rounds SET status='claimed' WHERE id=r;RAISE EXCEPTION 'ordinary paid claim before research';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM public.multi_rounds WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052')<>1 OR (SELECT count(*) FROM public.research_calls WHERE job_id=current_setting('fixture.native_research_job')::uuid AND step_key='reservation')<>1 OR NOT EXISTS(SELECT 1 FROM public.multi_memory_messages WHERE round_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052' AND role='user' AND research_job_id=current_setting('fixture.native_research_job')::uuid) THEN RAISE EXCEPTION 'atomic round/search binding missing';END IF;
END $f$;
SET ROLE service_role;
DO $f$ DECLARE job uuid:=current_setting('fixture.native_research_job')::uuid;j public.research_jobs;receipt uuid;BEGIN
 j:=public.research_claim(job);IF j.id<>job OR j.status<>'running' THEN RAISE EXCEPTION 'native worker claim denied';END IF;
 BEGIN PERFORM public.research_begin_call(job,'unapproved:0',1);RAISE EXCEPTION 'invalid paid step admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 receipt:=public.research_begin_call(job,'search:0',1);
 PERFORM public.research_finish_step(job,receipt,'{}','ready','fixture ready','[{"label":"S1","url":"https://native.fixture.invalid","title":"fixture","content":"synthetic source","published_at":null,"fetched_at":"2026-12-29T12:00:00Z"}]',NULL,1);
 BEGIN PERFORM public.research_answer_claim(job,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052','chatgpt');RAISE EXCEPTION 'generic answer claim admitted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Native research answer requires exact attempt' THEN RAISE;END IF;END;
END $f$;
RESET ROLE;
DO $f$ DECLARE job uuid:=current_setting('fixture.native_research_job')::uuid;BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.research_jobs WHERE id=job AND status='ready' AND spent=1) OR NOT EXISTS(SELECT 1 FROM public.research_sources WHERE job_id=job AND label='S1') THEN RAISE EXCEPTION 'worker result not retained';END IF;
 BEGIN UPDATE public.research_jobs SET status='cancelled' WHERE id=job;RAISE EXCEPTION 'generic cancellation admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN DELETE FROM public.research_jobs WHERE id=job;RAISE EXCEPTION 'generic deletion admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
-- File + research uses actual native verified upload/create path and binds the same immutable user row.
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_upload_prepare_v3('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab053','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab054','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab055','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab056','[{"name":"fixture.txt","ext":"txt","mime":"text/plain","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]',ARRAY['gpt-6-sol','gemini-3-7-flash']);IF x->>'state'<>'prepared' THEN RAISE EXCEPTION 'file research prepare %',x;END IF;
 PERFORM set_config('fixture.native_research_batch',x->>'batch',false);PERFORM set_config('fixture.native_research_item',x->'items'->0->>'item',false);
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_upload_claim_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',current_setting('fixture.native_research_batch')::uuid,current_setting('fixture.native_research_item')::uuid);
 IF x->>'state'<>'admitted' THEN RAISE EXCEPTION 'file research claim %',x;END IF;
 PERFORM set_config('fixture.native_research_file_path',x->>'path',false);PERFORM set_config('fixture.native_research_file_claim',x->>'claim',false);
END $f$;
RESET ROLE;
-- Synthetic Storage metadata only; actual byte path already verified separately.
INSERT INTO storage.objects(id,bucket_id,name,version,metadata)VALUES(gen_random_uuid(),'chat-attachments',current_setting('fixture.native_research_file_path'),'research-file-receipt','{"size":12,"mimetype":"text/plain"}');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab053';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab054';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab055';batch uuid:=current_setting('fixture.native_research_batch')::uuid;p jsonb:=current_setting('fixture.native_research_plan')::jsonb;x jsonb;j uuid;BEGIN
 x:=public.multi_041_upload_ack_v2(a,batch,current_setting('fixture.native_research_item')::uuid,current_setting('fixture.native_research_file_claim')::uuid,'received',repeat('a',64));IF x->>'state'<>'received' THEN RAISE EXCEPTION 'file research ack %',x;END IF;
 x:=public.multi_041_create_research_v2(a,s,'aal2',c,b,r,batch,p,'research question','deep',true);IF x->>'researchStatus'<>'queued' THEN RAISE EXCEPTION 'file research round %',x;END IF;
 j:=(x->>'researchId')::uuid;PERFORM set_config('fixture.native_file_research_job',j::text,false);
 x:=public.multi_041_create_research_v2(a,s,'aal2',c,b,r,batch,p,'research question','deep',true);IF x->>'researchId'<>j::text THEN RAISE EXCEPTION 'file research replay duplicated';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_messages WHERE round_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab055' AND role='user' AND research_job_id=current_setting('fixture.native_file_research_job')::uuid AND attachments->0->>'path'=current_setting('fixture.native_research_file_path')) OR (SELECT count(*) FROM public.research_calls WHERE job_id=current_setting('fixture.native_file_research_job')::uuid AND step_key='reservation' AND reserved=12)<>1 THEN RAISE EXCEPTION 'file+research atomic identity missing';END IF;
 RAISE NOTICE 'SHARED_NATIVE_RESEARCH_BINDING_PASS existing public round and budget routines, exact consent/query, one research job per native round, file+research atomic, scoped worker, no generic claimed answer/delete';
END $f$;
