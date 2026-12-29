-- Native browser/app worker advance is exact owner, active session and round.
BEGIN;
CREATE FUNCTION public.multi_041_research_step_v3(p_owner uuid,p_session uuid,p_aal text,p_round uuid,p_job uuid) RETURNS public.research_jobs
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE c uuid;j public.research_jobs%ROWTYPE;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT r.chat_id INTO c FROM public.multi_rounds r JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.round_id=r.id AND b.chat_id=r.chat_id AND b.branch_id=r.branch_id AND b.user_id=r.user_id WHERE r.id=p_round AND r.user_id=p_owner AND b.job_id=p_job;
 IF NOT FOUND THEN RAISE EXCEPTION 'native research worker scope denied' USING ERRCODE='42501';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(c::text,41));
 IF NOT EXISTS(SELECT 1 FROM public.research_jobs x JOIN ravdic_shared_route_private.native_multi_research_bindings b ON b.job_id=x.id AND b.round_id=x.native_multi_round_id AND b.user_id=x.user_id AND b.request_id=x.request_id WHERE x.id=p_job AND x.user_id=p_owner AND b.round_id=p_round AND b.chat_id=c) THEN RAISE EXCEPTION 'native research worker scope denied' USING ERRCODE='42501';END IF;
 IF NOT ravdic_shared_route_private.native_multi_research_worker_allowed(p_job,p_owner) THEN RETURN NULL;END IF;
 j:=public.research_claim(p_job);
 IF j.id IS NOT NULL AND (j.id IS DISTINCT FROM p_job OR j.user_id IS DISTINCT FROM p_owner OR j.native_multi_round_id IS DISTINCT FROM p_round) THEN RAISE EXCEPTION 'native research claim mismatch' USING ERRCODE='42501';END IF;
 RETURN j;
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_research_step_v3(uuid,uuid,text,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_research_step_v3(uuid,uuid,text,uuid,uuid) TO service_role;
COMMIT;
