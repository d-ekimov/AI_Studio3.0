-- Recovery and negotiated capability: no new feature enabled.
BEGIN;
CREATE FUNCTION public.multi_041_upload_for_branch_v2(p_expected uuid,p_chat uuid,p_branch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;bid uuid;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT batch_id INTO bid FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=u AND chat_id=p_chat AND branch_id=p_branch AND state IN('prepared','ready','cancelling') ORDER BY batch_id LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 RETURN ravdic_shared_route_private.native_multi_batch_result(u,bid);
END $f$;
CREATE FUNCTION public.multi_041_pending_uploads_v2(p_expected uuid,p_after uuid DEFAULT NULL,p_limit integer DEFAULT 20) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;rows jsonb;next_id uuid;ids uuid[];n int;lim int:=greatest(1,least(coalesce(p_limit,20),20));BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT coalesce(array_agg(x.batch_id ORDER BY x.batch_id),'{}'::uuid[]) INTO ids FROM (SELECT batch_id FROM ravdic_shared_route_private.native_multi_batches WHERE user_id=u AND state IN('prepared','ready','cancelling') AND (p_after IS NULL OR batch_id>p_after) ORDER BY batch_id LIMIT lim+1) x;
 n:=cardinality(ids);SELECT coalesce(jsonb_agg(ravdic_shared_route_private.native_multi_batch_result(u,x) ORDER BY ord),'[]'::jsonb) INTO rows FROM unnest(ids[1:lim]) WITH ORDINALITY AS z(x,ord);
 next_id:=CASE WHEN n>lim THEN ids[lim] ELSE NULL END;
 RETURN jsonb_build_object('state','ready','rows',rows,'next_after',next_id);
END $f$;
CREATE FUNCTION public.multi_041_rich_capabilities_v2(p_owner uuid,p_session uuid,p_aal text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 RETURN jsonb_build_object('richHistoryVersion',1,'nativeCleanupVersion',1,'richAttachments',ravdic_shared_route_private.native_multi_upload_enabled());
END $f$;
REVOKE ALL ON FUNCTION public.multi_041_upload_for_branch_v2(uuid,uuid,uuid),public.multi_041_pending_uploads_v2(uuid,uuid,integer),public.multi_041_rich_capabilities_v2(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_upload_for_branch_v2(uuid,uuid,uuid),public.multi_041_pending_uploads_v2(uuid,uuid,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.multi_041_rich_capabilities_v2(uuid,uuid,text) TO service_role;
COMMIT;
