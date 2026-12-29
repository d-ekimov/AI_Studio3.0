\set ON_ERROR_STOP on
\ir shared-research-binding-test.sql
\ir shared-grounded-answer-candidate.sql
GRANT SELECT ON public.research_sources TO service_role;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac02';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;BEGIN
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'research_answer_pending' THEN RAISE EXCEPTION 'disabled grounded claim allowed';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET research_answer_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac02';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';j uuid:=current_setting('fixture.research_job')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'admitted' OR r->>'researchId'<>j::text THEN RAISE EXCEPTION 'grounded claim failed: %',r;END IF;
 PERFORM set_config('fixture.grounded_claim',r->>'claim',false);
 BEGIN PERFORM public.research_answer_claim(j,gen_random_uuid(),'chatgpt');RAISE EXCEPTION 'foreign answer request admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.research_answer_claim(j,rq,'chatgpt');IF r->>'claimed'<>'true' THEN RAISE EXCEPTION 'grounded receipt not claimed';END IF;PERFORM set_config('fixture.grounded_receipt',r->>'id',false);
 r:=public.research_answer_claim(j,rq,'chatgpt');IF r->>'claimed'<>'false' THEN RAISE EXCEPTION 'grounded receipt duplicated';END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,current_setting('fixture.grounded_claim')::uuid,'answered','unverified');IF r->>'state'<>'research_answer_pending' THEN RAISE EXCEPTION 'plain settle bypassed research';END IF;
 r:=public.ai_shared_research_answer_settle_v2(a,c,rq,current_setting('fixture.grounded_claim')::uuid);IF r->>'state'<>'unknown' THEN RAISE EXCEPTION 'missing receipt falsely completed';END IF;
END $f$;
RESET ROLE;
-- Synthetic grounded provider receipt; no real generation.
SET ROLE service_role;
UPDATE public.research_calls SET status='succeeded',result=jsonb_build_object('content','verified grounded fixture','model','chatgpt','research_job_id',current_setting('fixture.research_job'),'citations',jsonb_build_array(jsonb_build_object('source_id',(SELECT id FROM public.research_sources WHERE job_id=current_setting('fixture.research_job')::uuid LIMIT 1),'label','S1','url','https://fixture.invalid','quote','synthetic'))) WHERE id=current_setting('fixture.grounded_receipt')::uuid;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac02';cl uuid:=current_setting('fixture.grounded_claim')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_research_answer_settle_v2(a,c,rq,cl);IF r->>'state'<>'settled' OR r->>'revision'<>'4' THEN RAISE EXCEPTION 'grounded settlement failed: %',r;END IF;
 r:=public.ai_shared_research_answer_settle_v2(a,c,rq,cl);IF r->>'state'<>'settled' OR r->>'revision'<>'4' THEN RAISE EXCEPTION 'grounded replay failed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM public.ai_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01' AND role='assistant' AND content='verified grounded fixture' AND citations->0->>'label'='S1')<>1 OR (SELECT count(*) FROM public.research_calls WHERE job_id=current_setting('fixture.research_job')::uuid AND step_key LIKE 'answer:%')<>1 THEN RAISE EXCEPTION 'exact grounded answer not retained';END IF;
 RAISE NOTICE 'SHARED_GROUNDED_RECEIPT_PASS one exact logical research answer, late verified receipt, one physical assistant and citations, no plain bypass';
END $f$;
