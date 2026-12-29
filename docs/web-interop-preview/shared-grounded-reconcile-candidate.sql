-- PRODUCTION-SHAPED DRAFT only. Reconcile an existing exact research receipt; never starts provider.
BEGIN;
CREATE FUNCTION public.ai_shared_research_answer_reconcile_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE; rec jsonb;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 PERFORM set_config('ravdic.shared_service_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=p_chat AND request_id=p_request FOR UPDATE;
 IF NOT FOUND OR t.research_job_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='settled' THEN RETURN jsonb_build_object('state','settled','revision',t.settled_revision);END IF;
 IF t.state NOT IN('claimed','unknown','reconcile') OR t.claim_id IS NULL THEN RETURN jsonb_build_object('state',t.state,'revision',t.prepared_revision);END IF;
 rec:=ravdic_shared_route_private.exact_grounded_receipt(p_owner,p_chat,p_request,t.research_job_id,t.model);
 IF rec->>'state'<>'ready' THEN RETURN jsonb_build_object('state',CASE WHEN rec->>'state'='conflict' THEN 'reconcile' ELSE t.state END,'revision',t.prepared_revision);END IF;
 RETURN public.ai_shared_research_answer_settle_v2(p_owner,p_chat,p_request,t.claim_id);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_research_answer_reconcile_v2(uuid,uuid,text,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_settler;
ALTER FUNCTION public.ai_shared_research_answer_reconcile_v2(uuid,uuid,text,uuid,uuid) OWNER TO ravdic_shared_settler;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_settler;
GRANT EXECUTE ON FUNCTION public.ai_shared_research_answer_reconcile_v2(uuid,uuid,text,uuid,uuid) TO service_role;
COMMIT;
