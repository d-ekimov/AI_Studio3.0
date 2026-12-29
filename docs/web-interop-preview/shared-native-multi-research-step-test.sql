\set ON_ERROR_STOP on
\ir shared-native-multi-grounded-receipts-test.sql
CREATE TABLE public.ai_messages(id uuid PRIMARY KEY,research_job_id uuid REFERENCES public.research_jobs(id));
CREATE TABLE ravdic_shared_route_private.retired_research_calls(user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,call_id uuid PRIMARY KEY);
\ir shared-native-multi-research-cleanup-candidate.sql
\ir shared-native-multi-research-step-candidate.sql
UPDATE public.multi_rounds SET step_cursor=0,steps='[{"index":0,"modelId":"gpt-6-sol","status":"waiting"},{"index":1,"modelId":"gemini-3-7-flash","status":"waiting"}]' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab055';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab055';job uuid:=current_setting('fixture.native_file_research_job')::uuid;j public.research_jobs;BEGIN
 BEGIN PERFORM public.multi_041_research_step_v3(a,gen_random_uuid(),'aal2',r,job);RAISE EXCEPTION 'wrong session step';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_research_step_v3(a,s,'aal2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052',job);RAISE EXCEPTION 'wrong round step';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 j:=public.multi_041_research_step_v3(a,s,'aal2',r,job);IF j.id IS NOT NULL THEN RAISE EXCEPTION 'disabled step dispatched';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET native_multi_research_answers_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab055';job uuid:=current_setting('fixture.native_file_research_job')::uuid;j public.research_jobs;x jsonb;BEGIN
 j:=public.multi_041_research_step_v3(a,s,'aal2',r,job);IF j.id<>job OR j.native_multi_round_id<>r OR j.status<>'running' THEN RAISE EXCEPTION 'exact native step not claimed';END IF;
 j:=public.multi_041_research_step_v3(a,s,'aal2',r,job);IF j.id IS NOT NULL THEN RAISE EXCEPTION 'duplicate native research worker';END IF;
 x:=public.multi_041_research_cancel_v2(a,s,'aal2',r,true);IF x->>'researchStatus'<>'cancelled' THEN RAISE EXCEPTION 'idle leased worker not cancelled';END IF;
 j:=public.multi_041_research_step_v3(a,s,'aal2',r,job);IF j.id IS NOT NULL THEN RAISE EXCEPTION 'cancelled research worker claimed';END IF;
 BEGIN PERFORM public.research_begin_call(job,'search:0',2);RAISE EXCEPTION 'late worker started a paid call';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Research call denied or budget exhausted' THEN RAISE;END IF;END;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN PERFORM public.multi_041_research_step_v3('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab055',current_setting('fixture.native_file_research_job')::uuid);RAISE EXCEPTION 'direct client worker';EXCEPTION WHEN insufficient_privilege THEN NULL;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM public.research_calls WHERE job_id=current_setting('fixture.native_file_research_job')::uuid)<>1 THEN RAISE EXCEPTION 'new paid call without verified worker';END IF;
 RAISE NOTICE 'SHARED_NATIVE_RESEARCH_STEP_PASS exact verified session, job and round, disabled/duplicate/cancelled worker blocked, no extra paid call';
END $f$;
