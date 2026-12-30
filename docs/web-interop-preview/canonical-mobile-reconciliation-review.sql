-- Review-only candidate, never install in production. Included inside a fixture transaction.
-- The output is a bounded, owner-scoped summary and a snapshot digest, never task text.
CREATE FUNCTION public.ai_shared_workspace_reconciliation_review_v2(
 p_owner uuid,p_session uuid,p_aal text,p_confirmed boolean,p_review_digest text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE result jsonb; digest text; current_head boolean;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_review_digest IS NOT NULL AND p_review_digest!~'^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('state','invalid');END IF;
 -- Single statement MVCC snapshot. No lock ordering inversion with v1 writes.
 -- Hash covers exact bytes of both logical sources, not a heuristic match.
 WITH m AS MATERIALIZED(
 SELECT kind,revision,mutation_id,payload,updated_at,coalesce(public.ai_mobile_workspace_payload_valid_v1(kind,payload),false) valid
 FROM public.ai_mobile_workspace_records WHERE user_id=p_owner AND kind IN('projects','tasks')
 ), mp AS MATERIALIZED(
 SELECT value AS p FROM m CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN kind='projects' AND valid THEN payload ELSE '[]'::jsonb END)
 ), own AS MATERIALIZED(
 SELECT ravdic_shared_route_private.workspace_payload(p_owner) AS p
 ), totals AS(
 SELECT count(*)::int AS source_count,coalesce(bool_and(valid),true) AS valid,
 coalesce(sum(CASE WHEN kind='projects' AND valid THEN jsonb_array_length(payload) ELSE 0 END),0) AS projects,
 coalesce(sum(CASE WHEN kind='tasks' AND valid THEN jsonb_array_length(payload->'names') ELSE 0 END),0) AS personal_tasks,
 coalesce(jsonb_agg(jsonb_build_object('kind',kind,'revision',revision,'mutationId',mutation_id,'payload',payload,'updatedAt',updated_at) ORDER BY kind),'[]'::jsonb) AS exact_source,
 coalesce(jsonb_agg(jsonb_build_object('kind',kind,'revision',revision) ORDER BY kind),'[]'::jsonb) AS revisions FROM m
 ), details AS(
 SELECT coalesce(sum(jsonb_array_length(p->'tasks')),0) AS project_tasks,
 count(*) FILTER(WHERE EXISTS(SELECT 1 FROM public.ai_projects q WHERE q.user_id=p_owner AND (q.id::text=mp.p->>'id' OR 'cloud-'||q.id::text=mp.p->>'id'))) AS own_exact_project_ids
 FROM mp
 )
 SELECT encode(sha256(convert_to(jsonb_build_object('version',1,'owner',p_owner,'source',totals.exact_source,'canonical',own.p)::text,'UTF8')),'hex'),
 EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_heads WHERE user_id=p_owner),
 jsonb_build_object('sourceCount',totals.source_count,'sourceRevisions',totals.revisions,'mobileProjects',totals.projects,'mobilePersonalTasks',totals.personal_tasks,'mobileProjectTasks',details.project_tasks,
 'ownExactProjectIds',details.own_exact_project_ids,'webProjects',jsonb_array_length(own.p->'projects'),'webTasks',jsonb_array_length(own.p->'tasks'),'validSource',totals.valid,'boundedCanonical',ravdic_shared_route_private.workspace_payload_bounded(own.p))
 INTO digest,current_head,result FROM totals CROSS JOIN details CROSS JOIN own;
 IF current_head THEN RETURN jsonb_build_object('state','already_enrolled');END IF;
 IF (result->>'validSource')::boolean IS DISTINCT FROM true OR (result->>'boundedCanonical')::boolean IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','unsupported');END IF;
 IF p_review_digest IS NOT NULL AND p_review_digest IS DISTINCT FROM digest THEN RETURN jsonb_build_object('state','review_stale');END IF;
 -- Even empty legacy rows require an explicit future migration plan.
 -- Exact project IDs are only a review hint, never a task identity.
 RETURN result||jsonb_build_object('state',CASE WHEN (result->>'sourceCount')::int=0 THEN 'no_legacy_source' ELSE 'legacy_mobile_review_required' END,'reviewDigest',digest,'automaticImport',false,'enrollmentAllowed',false,'taskIdentityInferred',false);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_workspace_reconciliation_review_v2(uuid,uuid,text,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_workspace_reconciliation_review_v2(uuid,uuid,text,boolean,text) TO service_role;
