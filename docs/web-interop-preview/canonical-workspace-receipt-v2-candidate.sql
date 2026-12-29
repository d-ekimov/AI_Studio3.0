-- Read-only exact receipt reconciliation for an uncertain web/mobile mutation.
BEGIN;
CREATE FUNCTION public.ai_shared_workspace_receipt_v2(p_expected uuid,p_mutation uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;head ravdic_shared_route_private.workspace_heads%ROWTYPE;r ravdic_shared_route_private.workspace_receipts%ROWTYPE;p jsonb;BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 IF p_mutation IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 SELECT * INTO STRICT head FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u FOR SHARE;
 SELECT * INTO r FROM ravdic_shared_route_private.workspace_receipts WHERE user_id=u AND mutation_id=p_mutation;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found','mutationId',p_mutation,'revision',head.revision);END IF;
 p:=ravdic_shared_route_private.workspace_payload(u);
 IF NOT ravdic_shared_route_private.workspace_payload_bounded(p) THEN RETURN jsonb_build_object('state','capacity');END IF;
 RETURN jsonb_build_object('state','replayed','mutationId',r.mutation_id,'appliedRevision',r.applied_revision,'revision',head.revision,'payload',p);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_workspace_receipt_v2(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_workspace_receipt_v2(uuid,uuid) TO authenticated;
COMMIT;
