\set ON_ERROR_STOP on
\ir shared-native-multi-research-binding-test.sql
ALTER TABLE public.multi_rounds ADD COLUMN replies jsonb NOT NULL DEFAULT '[]',ADD COLUMN reason text,ADD COLUMN stop_requested boolean NOT NULL DEFAULT false;
CREATE TABLE public.multi_041_attempts(id uuid PRIMARY KEY,round_id uuid NOT NULL REFERENCES public.multi_rounds(id) ON DELETE CASCADE,step_index integer NOT NULL,model_id text NOT NULL,status text NOT NULL,reason text,provider_ref text,http_status integer,reported_model text,response jsonb,started_at timestamptz NOT NULL DEFAULT clock_timestamp(),sent_at timestamptz,finished_at timestamptz);
GRANT SELECT,INSERT,UPDATE,DELETE ON public.multi_041_attempts TO service_role;
GRANT SELECT,UPDATE ON public.research_calls TO service_role;
CREATE FUNCTION ravdic_shared_route_private.research_alias(p_model text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT CASE p_model WHEN 'chatgpt' THEN 'chatgpt' WHEN 'gpt-6-sol' THEN 'chatgpt' WHEN 'deepseek' THEN 'deepseek' WHEN 'deepseek-v4-1-flash' THEN 'deepseek' WHEN 'gemini' THEN 'gemini' WHEN 'gemini-3-7-flash' THEN 'gemini' END
$f$;
\ir shared-native-multi-grounded-receipts-candidate.sql
\i /tmp/ravdic-native-grounded-claim.sql
\i /tmp/ravdic-native-grounded-step.sql
REVOKE ALL ON FUNCTION public.multi_041_step(uuid,uuid,text,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.multi_041_step(uuid,uuid,text,uuid,jsonb) TO service_role;
UPDATE public.multi_rounds SET step_cursor=0,steps='[{"index":0,"modelId":"gpt-6-sol","status":"waiting"},{"index":1,"modelId":"gemini-3-7-flash","status":"waiting"}]' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052';job uuid:=current_setting('fixture.native_research_job')::uuid;state public.multi_rounds%ROWTYPE;at uuid;x jsonb;BEGIN
 SELECT * INTO state FROM public.multi_041_step(r,a,'claim',NULL,'{"index":0}');at:=state.attempt_id;IF state.status<>'claimed' OR at IS NULL THEN RAISE EXCEPTION 'native grounded claim failed';END IF;
 BEGIN PERFORM public.multi_041_research_answer_claim_v2(a,s,'aal2',r,at,job,'gpt-6-sol');RAISE EXCEPTION 'before sent answer claim';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 SELECT * INTO state FROM public.multi_041_step(r,a,'sent',at,'{}');IF state.steps->0->>'status'<>'sent' THEN RAISE EXCEPTION 'sent not recorded';END IF;
 BEGIN PERFORM public.research_answer_claim(job,r,'chatgpt');RAISE EXCEPTION 'generic answer bypass';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Native research answer requires exact attempt' THEN RAISE;END IF;END;
 BEGIN PERFORM public.multi_041_research_answer_claim_v2(a,s,'aal2',r,gen_random_uuid(),job,'gpt-6-sol');RAISE EXCEPTION 'wrong attempt admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.multi_041_research_answer_claim_v2(a,s,'aal2',r,at,job,'gpt-6-sol');IF x->>'claimed'<>'true' THEN RAISE EXCEPTION 'exact answer not claimed %',x;END IF;
 PERFORM set_config('fixture.native_grounded_first',x->>'id',false);PERFORM set_config('fixture.native_grounded_first_attempt',at::text,false);
 x:=public.multi_041_research_answer_claim_v2(a,s,'aal2',r,at,job,'gpt-6-sol');IF x->>'claimed'<>'false' OR x->>'id'<>current_setting('fixture.native_grounded_first') THEN RAISE EXCEPTION 'exact answer repeated';END IF;
 SELECT * INTO state FROM public.multi_041_step(r,a,'receive',at,'{"modelId":"gpt-6-sol","text":"unverified caller text"}');IF state.id IS NOT NULL THEN RAISE EXCEPTION 'unverified native reply persisted';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ BEGIN
 BEGIN UPDATE public.research_calls SET status='succeeded',result='{"content":"fake","model":"chatgpt","citations":[]}' WHERE id=current_setting('fixture.native_grounded_first')::uuid;RAISE EXCEPTION 'invalid grounded receipt accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
-- Synthetic result models the exact durable provider receipt. No real provider.
UPDATE public.research_calls SET status='succeeded',result=jsonb_build_object('content','verified first answer','model','chatgpt','research_job_id',current_setting('fixture.native_research_job'),'citations',jsonb_build_array(jsonb_build_object('source_id',(SELECT id FROM public.research_sources WHERE job_id=current_setting('fixture.native_research_job')::uuid LIMIT 1),'label','S1','url','https://native.fixture.invalid','quote','synthetic source'))),usage='{"answer":{"prompt_tokens":12,"completion_tokens":8}}' WHERE id=current_setting('fixture.native_grounded_first')::uuid;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';job uuid:=current_setting('fixture.native_research_job')::uuid;state public.multi_rounds%ROWTYPE;at uuid;x jsonb;BEGIN
 SELECT * INTO state FROM public.multi_041_step(r,a,'status',NULL,'{}');IF state.step_cursor<>1 OR state.replies->0->>'text'<>'verified first answer' OR state.replies->0->'citations'->0->>'label'<>'S1' THEN RAISE EXCEPTION 'durable first receipt not recovered';END IF;
 SELECT * INTO state FROM public.multi_041_step(r,a,'status',NULL,'{}');IF state.step_cursor<>1 OR jsonb_array_length(state.replies)<>1 THEN RAISE EXCEPTION 'first answer duplicated';END IF;
 SELECT * INTO state FROM public.multi_041_step(r,a,'claim',NULL,'{"index":1}');at:=state.attempt_id;
 SELECT * INTO state FROM public.multi_041_step(r,a,'sent',at,'{}');IF state.steps->1->>'status'<>'sent' THEN RAISE EXCEPTION 'second sent failed';END IF;
 x:=public.multi_041_research_answer_claim_v2(a,s,'aal2',r,at,job,'gemini-3-7-flash');IF x->>'claimed'<>'true' THEN RAISE EXCEPTION 'second exact answer claim failed';END IF;
 PERFORM set_config('fixture.native_grounded_second',x->>'id',false);
 SELECT * INTO state FROM public.multi_041_step(r,a,'unknown',at,'{"reason":"fixture timeout"}');IF state.status<>'settlement_unknown' THEN RAISE EXCEPTION 'unknown not retained';END IF;
END $f$;
RESET ROLE;
UPDATE public.research_calls SET status='succeeded',result=jsonb_build_object('content','verified late answer','model','gemini','research_job_id',current_setting('fixture.native_research_job'),'citations',jsonb_build_array(jsonb_build_object('source_id',(SELECT id FROM public.research_sources WHERE job_id=current_setting('fixture.native_research_job')::uuid LIMIT 1),'label','S1','url','https://native.fixture.invalid','quote','synthetic source'))),usage='{"answer":{"prompt_tokens":20,"completion_tokens":9}}' WHERE id=current_setting('fixture.native_grounded_second')::uuid;
UPDATE ravdic_shared_route_private.control SET native_multi_research_answers_ready=false;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052';state public.multi_rounds%ROWTYPE;BEGIN
 SELECT * INTO state FROM public.multi_041_step(r,a,'status',NULL,'{}');IF state.status<>'completed' OR state.step_cursor<>2 OR state.replies->1->>'text'<>'verified late answer' THEN RAISE EXCEPTION 'late native receipt not recovered with charges disabled %',state.status;END IF;
END $f$;
RESET ROLE;
DO $f$ DECLARE r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052';job uuid:=current_setting('fixture.native_research_job')::uuid;BEGIN
 IF (SELECT count(*) FROM public.multi_memory_messages WHERE round_id=r AND role='assistant' AND research_job_id=job AND citations->0->>'label'='S1')<>2 OR (SELECT count(*) FROM public.research_calls WHERE job_id=job AND step_key LIKE 'answer:%')<>2 OR (SELECT count(*) FROM public.multi_041_attempts WHERE round_id=r AND status='completed')<>2 OR NOT EXISTS(SELECT 1 FROM public.multi_041_attempts WHERE round_id=r AND reason='reconciled_exact_receipt') THEN RAISE EXCEPTION 'receipt or citation reconciliation mismatch';END IF;
 RAISE NOTICE 'SHARED_NATIVE_GROUNDED_RECEIPTS_PASS exact per-attempt claims, no raw/unverified reply, citations retained, late receipt recovered without another provider, disabled new charges';
END $f$;
