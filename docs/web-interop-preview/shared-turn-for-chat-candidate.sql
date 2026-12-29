-- PRODUCTION-SHAPED DRAFT only. Recover an unresolved exact turn on another device.
BEGIN;
CREATE FUNCTION public.ai_shared_turn_for_chat_v2(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;j uuid;
BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled');
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT job_id INTO j FROM ravdic_shared_route_private.research_bindings WHERE user_id=u AND turn_request=t.request_id;
 RETURN jsonb_build_object('state',t.state,'request',t.request_id,'revision',t.prepared_revision,'model',t.model,'responseLength',t.response_length,'researchMode',t.research_mode,'researchId',j);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_turn_for_chat_v2(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_turn_for_chat_v2(uuid,uuid) OWNER TO ravdic_shared_writer;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION public.ai_shared_turn_for_chat_v2(uuid,uuid) TO authenticated;
COMMIT;
