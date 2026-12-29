-- Provider-reported Tavily evidence, distinct from legacy limiter estimates.
-- No price, independent account verification, or financial ledger mutation.
BEGIN;
CREATE SCHEMA ravdic_research_usage_private;
REVOKE ALL ON SCHEMA ravdic_research_usage_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ravdic_research_usage_private.tavily_reports(
 call_id uuid PRIMARY KEY REFERENCES public.research_calls(id) ON DELETE CASCADE,
 owner_id uuid NOT NULL,job_id uuid NOT NULL,endpoint text NOT NULL CHECK(endpoint IN('search','extract')),step_key text NOT NULL,
 reserved_credits integer NOT NULL CHECK(reserved_credits BETWEEN 1 AND 2),
 provider_request_id text UNIQUE CHECK(provider_request_id IS NULL OR provider_request_id~'^[A-Za-z0-9._:-]{1,160}$'),
 reported_credits integer CHECK(reported_credits IS NULL OR reported_credits>=0),
 evidence_state text NOT NULL CHECK(evidence_state IN('reported_unreconciled','missing_usage','missing_request_id','missing_both','over_limit','usage_mismatch')),
 evidence_digest bytea NOT NULL CHECK(octet_length(evidence_digest)=32),recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE ravdic_research_usage_private.tavily_reports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_research_usage_private.tavily_reports FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ravdic_research_tavily_report_v1(p_owner uuid,p_job uuid,p_call uuid,p_endpoint text,p_reserved integer,p_provider_request text,p_reported integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE c public.research_calls%ROWTYPE;j public.research_jobs%ROWTYPE;old ravdic_research_usage_private.tavily_reports%ROWTYPE;st text;fp bytea;BEGIN
 IF p_owner IS NULL OR p_job IS NULL OR p_call IS NULL OR p_endpoint IS NULL OR p_endpoint NOT IN('search','extract') OR p_reserved IS NULL OR p_reserved NOT BETWEEN 1 AND 2 OR p_reported<0 OR p_provider_request IS NOT NULL AND p_provider_request!~'^[A-Za-z0-9._:-]{1,160}$' THEN RETURN jsonb_build_object('state','invalid');END IF;
 SELECT * INTO c FROM public.research_calls WHERE id=p_call AND user_id=p_owner AND job_id=p_job FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO j FROM public.research_jobs WHERE id=p_job AND user_id=p_owner;
 IF NOT FOUND OR j.mode NOT IN('web','deep') OR c.reserved<>p_reserved OR c.step_key!~('^'||p_endpoint||':[0-9]+$') OR p_reserved<>(CASE WHEN p_endpoint='search' AND j.mode='deep' THEN 2 ELSE 1 END) THEN RETURN jsonb_build_object('state','scope_conflict');END IF;
 st:=CASE WHEN p_provider_request IS NULL AND p_reported IS NULL THEN 'missing_both' WHEN p_provider_request IS NULL THEN 'missing_request_id' WHEN p_reported IS NULL THEN 'missing_usage' WHEN p_reported>p_reserved THEN 'over_limit' WHEN p_endpoint='search' AND p_reported<>p_reserved THEN 'usage_mismatch' ELSE 'reported_unreconciled' END;
 fp:=sha256(convert_to(jsonb_build_array(p_owner,p_job,p_call,p_endpoint,c.step_key,p_reserved,p_provider_request,p_reported,st)::text,'UTF8'));
 SELECT * INTO old FROM ravdic_research_usage_private.tavily_reports WHERE call_id=p_call;
 IF FOUND THEN RETURN jsonb_build_object('state',CASE WHEN old.evidence_digest=fp THEN 'replayed' ELSE 'receipt_conflict' END,'evidenceState',old.evidence_state);END IF;
 IF c.status<>'requested' THEN RETURN jsonb_build_object('state','call_not_open');END IF;
 IF p_provider_request IS NOT NULL THEN
  PERFORM pg_advisory_xact_lock(hashtextextended('tavily-receipt:'||p_provider_request,0));
  IF EXISTS(SELECT 1 FROM ravdic_research_usage_private.tavily_reports WHERE provider_request_id=p_provider_request) THEN RETURN jsonb_build_object('state','receipt_conflict');END IF;
 END IF;
 INSERT INTO ravdic_research_usage_private.tavily_reports VALUES(p_call,p_owner,p_job,p_endpoint,c.step_key,p_reserved,p_provider_request,p_reported,st,fp,clock_timestamp());
 RETURN jsonb_build_object('state','saved','evidenceState',st);
END $f$;
REVOKE ALL ON FUNCTION public.ravdic_research_tavily_report_v1(uuid,uuid,uuid,text,integer,text,integer) FROM PUBLIC,anon,authenticated,service_role;
-- Future service-only grant alongside exact worker rollout. No account price or independent reconciliation.
ROLLBACK;
