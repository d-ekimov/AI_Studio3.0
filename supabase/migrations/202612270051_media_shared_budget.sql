-- Service-only shared prepaid balance reservation. Additive; no old history rewritten.
ALTER TABLE public.media_generation_tasks ADD COLUMN budget_reserved_rub numeric,
 ADD COLUMN budget_terminal_at timestamptz,
 ADD CONSTRAINT media_budget_reserved_check CHECK(budget_reserved_rub IS NULL OR (budget_reserved_rub>0 AND budget_reserved_rub<=2000));
CREATE TABLE public.media_budget_guard (singleton boolean PRIMARY KEY CHECK(singleton), revision bigint NOT NULL DEFAULT 0);
INSERT INTO public.media_budget_guard(singleton) VALUES(true);
ALTER TABLE public.media_budget_guard ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.media_budget_guard FROM PUBLIC,anon,authenticated;
GRANT SELECT,UPDATE ON public.media_budget_guard TO service_role;
CREATE FUNCTION public.media_budget_terminal_stamp() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
 -- A terminal result plus explicit cost is evidence of settlement; unknown
 -- or archived-unknown rows never silently release their reservation.
 IF NEW.status IN ('success','error','result_unavailable') AND NEW.reported_cost IS NOT NULL
 AND NEW.budget_terminal_at IS NULL THEN NEW.budget_terminal_at=clock_timestamp(); END IF;
 RETURN NEW;
END; $$;
REVOKE EXECUTE ON FUNCTION public.media_budget_terminal_stamp() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER media_budget_terminal_stamp BEFORE UPDATE ON public.media_generation_tasks
 FOR EACH ROW EXECUTE FUNCTION public.media_budget_terminal_stamp();
CREATE FUNCTION public.media_budget_snapshot_v2() RETURNS TABLE(revision bigint,observed_at timestamptz)
 LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
 PERFORM pg_advisory_xact_lock(417851229::bigint);
 RETURN QUERY SELECT g.revision,clock_timestamp() FROM public.media_budget_guard g WHERE g.singleton;
END; $$;
CREATE FUNCTION public.media_budget_outstanding_v2(p_observed_at timestamptz) RETURNS numeric
 LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT CASE WHEN EXISTS(SELECT 1 FROM public.media_generation_tasks
   WHERE budget_reserved_rub IS NULL AND status IN ('dispatching','processing','unknown','archived_unknown'))
 THEN NULL ELSE COALESCE(SUM(budget_reserved_rub),0) END
 FROM public.media_generation_tasks
 WHERE budget_reserved_rub IS NOT NULL AND
 (budget_terminal_at IS NULL OR budget_terminal_at>p_observed_at-interval '60 seconds');
$$;
CREATE FUNCTION public.media_task_claim_reserved_v2(p_user uuid,p_id text,p_kind text,p_model text,p_mode text,p_prompt text,p_fingerprint text,
 p_estimate numeric,p_balance numeric,p_revision bigint,p_observed_at timestamptz)
 RETURNS TABLE(claimed boolean,reason text) LANGUAGE plpgsql SET search_path='' AS $$
DECLARE current_revision bigint; outstanding numeric;
BEGIN
 PERFORM pg_advisory_xact_lock(417851229::bigint);
 SELECT g.revision INTO current_revision FROM public.media_budget_guard g WHERE g.singleton;
 IF p_estimate IS NULL OR NOT (p_estimate>0 AND p_estimate<=1000)
  OR p_balance IS NULL OR NOT (p_balance>=0 AND p_balance<=1000000000)
  OR p_observed_at IS NULL OR NOT isfinite(p_observed_at)
  OR p_observed_at>clock_timestamp()+interval '2 seconds'
  OR p_observed_at<clock_timestamp()-interval '30 seconds'
  OR p_revision IS DISTINCT FROM current_revision
 THEN RETURN QUERY SELECT false,'balance_stale'::text; RETURN; END IF;
 outstanding:=public.media_budget_outstanding_v2(p_observed_at);
 IF outstanding IS NULL THEN RETURN QUERY SELECT false,'balance_unverified'::text; RETURN; END IF;
 IF p_balance<outstanding+2*p_estimate THEN RETURN QUERY SELECT false,'insufficient_balance'::text; RETURN; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text,4783021));
 IF EXISTS(SELECT 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_id)
 OR EXISTS(SELECT 1 FROM public.media_generation_tasks WHERE user_id=p_user AND NOT archived AND status IN ('dispatching','unknown') AND request_id IS NULL)
 OR (SELECT count(*) FROM public.media_generation_tasks WHERE user_id=p_user AND NOT archived AND status='processing')>=3
 THEN RETURN QUERY SELECT false,'task_conflict'::text; RETURN; END IF;
 INSERT INTO public.media_generation_tasks(user_id,id,kind,model_id,mode,prompt,fingerprint,budget_reserved_rub)
 VALUES(p_user,p_id,p_kind,p_model,p_mode,p_prompt,p_fingerprint,2*p_estimate);
 UPDATE public.media_budget_guard SET revision=revision+1 WHERE singleton;
 RETURN QUERY SELECT true,'claimed'::text;
END; $$;
CREATE FUNCTION public.media_task_validate_reserved_v2(p_user uuid,p_id text,p_balance numeric)
 RETURNS boolean LANGUAGE plpgsql SET search_path='' AS $$
DECLARE outstanding numeric;
BEGIN
 PERFORM pg_advisory_xact_lock(417851229::bigint);
 IF p_balance IS NULL OR NOT (p_balance>=0 AND p_balance<=1000000000) THEN RETURN false; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_id
  AND NOT archived AND status='dispatching' AND request_id IS NULL AND budget_reserved_rub IS NOT NULL)
 THEN RETURN false; END IF;
 outstanding:=public.media_budget_outstanding_v2(clock_timestamp());
 RETURN outstanding IS NOT NULL AND p_balance>=outstanding;
END; $$;
REVOKE EXECUTE ON FUNCTION public.media_budget_snapshot_v2(),public.media_budget_outstanding_v2(timestamptz),
 public.media_task_claim_reserved_v2(uuid,text,text,text,text,text,text,numeric,numeric,bigint,timestamptz),
 public.media_task_validate_reserved_v2(uuid,text,numeric) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.media_budget_snapshot_v2(),public.media_budget_outstanding_v2(timestamptz),
 public.media_task_claim_reserved_v2(uuid,text,text,text,text,text,text,numeric,numeric,bigint,timestamptz),
 public.media_task_validate_reserved_v2(uuid,text,numeric) TO service_role;

-- A stale gateway version cannot start a task through the old unreserved RPC.
REVOKE EXECUTE ON FUNCTION public.media_task_claim(uuid,text,text,text,text,text,text) FROM service_role;
