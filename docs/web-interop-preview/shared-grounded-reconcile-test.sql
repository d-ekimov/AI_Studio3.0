\set ON_ERROR_STOP on
\ir shared-grounded-answer-test.sql
\ir shared-grounded-reconcile-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac11';r jsonb;BEGIN
 r:=public.ai_shared_research_prepare_v2(a,c,rq,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac12',4,'gemini','second fixture query','web',true);IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'new research prepare: %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac11';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;j public.research_jobs;cl uuid;
BEGIN
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);IF r->>'state'<>'queued' THEN RAISE EXCEPTION 'second start failed: %',r;END IF;
 j:=public.research_claim((r->>'researchId')::uuid);cl:=public.research_begin_call(j.id,'search:0',1);
 PERFORM public.research_finish_step(j.id,cl,'{}','ready','fixture ready','[{"label":"S1","url":"https://fixture.invalid/second","title":"fixture","content":"synthetic source","published_at":null,"fetched_at":"2026-12-29T12:00:00Z"}]',NULL,1);
 r:=public.ai_shared_research_mark_ready_v2(a,s,'aal2',c,rq);IF r->>'revision'<>'6' THEN RAISE EXCEPTION 'second ready failed';END IF;
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'second claim failed';END IF;
 r:=public.research_answer_claim(j.id,rq,'gemini');PERFORM set_config('fixture.second_grounded_receipt',r->>'id',false);PERFORM set_config('fixture.second_grounded_job',j.id::text,false);
 r:=public.ai_shared_research_answer_reconcile_v2(a,s,'aal2',c,rq);IF r->>'state'<>'claimed' THEN RAISE EXCEPTION 'pending reconciliation changed state';END IF;
 BEGIN PERFORM public.ai_shared_research_answer_reconcile_v2(a,gen_random_uuid(),'aal2',c,rq);RAISE EXCEPTION 'foreign session allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
UPDATE public.research_calls SET status='succeeded',result=jsonb_build_object('content','second grounded fixture','model','gemini','research_job_id',current_setting('fixture.second_grounded_job'),'citations',jsonb_build_array(jsonb_build_object('source_id',(SELECT id FROM public.research_sources WHERE job_id=current_setting('fixture.second_grounded_job')::uuid LIMIT 1),'label','S1','url','https://fixture.invalid/second'))) WHERE id=current_setting('fixture.second_grounded_receipt')::uuid;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac11';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;BEGIN
 r:=public.ai_shared_research_answer_reconcile_v2(a,s,'aal2',c,rq);IF r->>'state'<>'settled' OR r->>'revision'<>'7' THEN RAISE EXCEPTION 'receipt reconciliation failed: %',r;END IF;
 r:=public.ai_shared_research_answer_reconcile_v2(a,s,'aal2',c,rq);IF r->>'state'<>'settled' OR r->>'revision'<>'7' THEN RAISE EXCEPTION 'reconcile replay failed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM public.ai_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01' AND content='second grounded fixture')<>1 OR (SELECT count(*) FROM public.research_calls WHERE job_id=current_setting('fixture.second_grounded_job')::uuid AND step_key LIKE 'answer:%')<>1 THEN RAISE EXCEPTION 'reconcile duplicated answer';END IF;
 RAISE NOTICE 'SHARED_GROUNDED_RECONCILE_PASS pending wait, foreign session denied, same existing receipt recovered without provider';
END $f$;
