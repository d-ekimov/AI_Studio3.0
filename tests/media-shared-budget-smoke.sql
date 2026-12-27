-- Scratch database only. The older smoke creates unresolved legacy fixture rows.
DO $$
DECLARE a uuid:='00000000-0000-4000-8000-000000000001'; b uuid:='00000000-0000-4000-8000-000000000002'; s record; r record;
BEGIN
 IF has_function_privilege('authenticated','public.media_budget_snapshot_v2()','execute') OR has_function_privilege('anon','public.media_task_validate_reserved_v2(uuid,text,numeric)','execute') OR has_function_privilege('service_role','public.media_task_claim(uuid,text,text,text,text,text,text)','execute') THEN RAISE EXCEPTION 'permission boundary'; END IF;
 SELECT * INTO s FROM public.media_budget_snapshot_v2();
 SELECT * INTO r FROM public.media_task_claim_reserved_v2(a,repeat('c',32),'video','gemini-omni-flash-1-2','text','fixture',repeat('x',43),21,100,s.revision,s.observed_at);
 IF r.claimed OR r.reason<>'balance_unverified' THEN RAISE EXCEPTION 'legacy unknown reserve not fail-closed'; END IF;
 -- These are synthetic rows from the previous smoke only.
 TRUNCATE public.media_generation_tasks;
 SELECT * INTO s FROM public.media_budget_snapshot_v2();
 SELECT * INTO r FROM public.media_task_claim_reserved_v2(a,repeat('a',32),'video','gemini-omni-flash-1-2','text','fixture',repeat('x',43),21,41.99,s.revision,s.observed_at);
 IF r.claimed OR r.reason<>'insufficient_balance' OR EXISTS(SELECT 1 FROM public.media_generation_tasks) THEN RAISE EXCEPTION 'low balance dispatch'; END IF;
 SELECT * INTO r FROM public.media_task_claim_reserved_v2(a,repeat('a',32),'video','gemini-omni-flash-1-2','text','fixture',repeat('x',43),21,100,s.revision,s.observed_at);
 IF NOT r.claimed THEN RAISE EXCEPTION 'first reserve rejected'; END IF;
 -- A competing account uses the very same pre-claim balance observation.
 SELECT * INTO r FROM public.media_task_claim_reserved_v2(b,repeat('b',32),'video','gemini-omni-flash-1-2','image','fixture',repeat('x',43),21,100,s.revision,s.observed_at);
 IF r.claimed OR r.reason<>'balance_stale' THEN RAISE EXCEPTION 'stale concurrent claim accepted'; END IF;
 SELECT * INTO s FROM public.media_budget_snapshot_v2();
 SELECT * INTO r FROM public.media_task_claim_reserved_v2(b,repeat('b',32),'video','gemini-omni-flash-1-2','image','fixture',repeat('x',43),21,83.99,s.revision,s.observed_at);
 IF r.claimed OR r.reason<>'insufficient_balance' THEN RAISE EXCEPTION 'global reserve ignored'; END IF;
 SELECT * INTO r FROM public.media_task_claim_reserved_v2(b,repeat('b',32),'video','gemini-omni-flash-1-2','image','fixture',repeat('x',43),21,84,s.revision,s.observed_at);
 IF NOT r.claimed THEN RAISE EXCEPTION 'sufficient shared reserve rejected'; END IF;
 IF public.media_task_validate_reserved_v2(a,repeat('a',32),83.99) OR NOT public.media_task_validate_reserved_v2(a,repeat('a',32),84) THEN RAISE EXCEPTION 'second balance validation failed'; END IF;
 IF public.media_task_validate_reserved_v2(b,repeat('a',32),1000) THEN RAISE EXCEPTION 'wrong owner validation'; END IF;
 UPDATE public.media_generation_tasks SET status='success',request_id='1',reported_cost='21' WHERE user_id=a;
 IF public.media_budget_outstanding_v2(clock_timestamp())<>84 THEN RAISE EXCEPTION 'terminal reserve released before cooldown'; END IF;
 UPDATE public.media_generation_tasks SET budget_terminal_at=clock_timestamp()-interval '61 seconds' WHERE user_id=a;
 UPDATE public.media_generation_tasks SET status='archived_unknown',archived=true WHERE user_id=b;
 IF public.media_budget_outstanding_v2(clock_timestamp())<>42 THEN RAISE EXCEPTION 'unknown archive released reserve'; END IF;
END; $$;
