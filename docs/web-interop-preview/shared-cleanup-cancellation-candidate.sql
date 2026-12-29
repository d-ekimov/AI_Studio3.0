-- PRODUCTION-SHAPED DRAFT only. Safe cancellation of exact known uploads and research.
BEGIN;
ALTER TABLE ravdic_shared_route_private.upload_batches DROP CONSTRAINT upload_batches_state_check;
ALTER TABLE ravdic_shared_route_private.upload_batches ADD CHECK(state IN('prepared','ready','consumed','cancelled','cancelling'));
ALTER TABLE ravdic_shared_route_private.upload_items DROP CONSTRAINT upload_items_state_check;
ALTER TABLE ravdic_shared_route_private.upload_items ADD CHECK(state IN('pending','claimed','unknown','received','removed'));
GRANT DELETE ON ravdic_shared_route_private.upload_items TO ravdic_shared_writer;
REVOKE EXECUTE ON FUNCTION public.ai_shared_upload_cancel_empty_v2(uuid,uuid,boolean) FROM authenticated;
CREATE FUNCTION ravdic_shared_route_private.pending_upload_objects(p_owner uuid,p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items i JOIN storage.objects o ON o.bucket_id='chat-attachments' AND o.name=i.path WHERE i.user_id=p_owner AND i.batch_id=p_batch AND i.state='pending')
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.pending_upload_objects(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.pending_upload_objects(uuid,uuid) TO ravdic_shared_writer;
CREATE FUNCTION public.ai_shared_upload_for_chat_v2(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;b uuid;
BEGIN u:=ravdic_shared_route_private.assert_upload_owner(p_expected);
 SELECT batch_id INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=u AND chat_id=p_chat AND state NOT IN('consumed','cancelled');
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;RETURN ravdic_shared_route_private.upload_batch_result(u,b);
END $f$;
CREATE FUNCTION public.ai_shared_upload_cancel_prepare_v2(p_expected uuid,p_batch uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;b ravdic_shared_route_private.upload_batches%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;nr bigint;
BEGIN u:=ravdic_shared_route_private.assert_upload_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=u AND batch_id=p_batch FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.state IN('consumed','cancelled','cancelling') THEN RETURN jsonb_build_object('state',b.state,'revision',b.revision,'batch',b.batch_id);END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=b.chat_id FOR UPDATE;
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM b.revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 -- An unknown or in-flight upload cannot be treated as absent merely on a timeout.
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE user_id=u AND batch_id=p_batch AND state IN('claimed','unknown')) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 IF ravdic_shared_route_private.pending_upload_objects(u,p_batch) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE user_id=u AND batch_id=p_batch AND state='received' AND NOT ravdic_shared_route_private.upload_object_matches(u,p_batch,item_id)) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE user_id=u AND batch_id=p_batch AND state='received') THEN
  nr:=b.revision+1;DELETE FROM ravdic_shared_route_private.upload_items WHERE user_id=u AND batch_id=p_batch;
  UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=u AND chat_id=b.chat_id;
  UPDATE ravdic_shared_route_private.upload_batches SET state='cancelled',revision=nr WHERE user_id=u AND batch_id=p_batch;
  RETURN jsonb_build_object('state','cancelled','revision',nr);
 END IF;
 UPDATE ravdic_shared_route_private.upload_batches SET state='cancelling' WHERE user_id=u AND batch_id=p_batch;
 RETURN jsonb_build_object('state','cancelling','batch',p_batch,'revision',b.revision);
END $f$;
CREATE FUNCTION public.ai_shared_upload_cleanup_plan_v2(p_owner uuid,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.upload_batches%ROWTYPE;paths jsonb;
BEGIN
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND batch_id=p_batch;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.state='cancelled' THEN RETURN jsonb_build_object('state','cancelled','revision',b.revision);END IF;
 IF b.state<>'cancelling' THEN RETURN jsonb_build_object('state','conflict');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('path',path,'state',ravdic_shared_route_private.current_delete_object(p_owner,b.chat_id,path,object_id,object_version)) ORDER BY ordinal),'[]') INTO paths FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch AND state='received';
 RETURN jsonb_build_object('state','cancelling','chat_id',b.chat_id,'paths',paths);
END $f$;
CREATE FUNCTION public.ai_shared_upload_cleanup_ack_v2(p_owner uuid,p_batch uuid,p_path text,p_absent boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.upload_batches%ROWTYPE;i ravdic_shared_route_private.upload_items%ROWTYPE;
BEGIN
 IF p_owner IS NULL OR p_absent IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','not_verified');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND batch_id=p_batch FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.state='cancelled' THEN RETURN jsonb_build_object('state','gone');END IF;
 IF b.state<>'cancelling' THEN RETURN jsonb_build_object('state','conflict');END IF;
 SELECT * INTO i FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch AND path=p_path FOR UPDATE;
 IF NOT FOUND OR i.state NOT IN('received','removed') THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF ravdic_shared_route_private.current_delete_object(p_owner,b.chat_id,i.path,i.object_id,i.object_version)<>'absent' THEN RETURN jsonb_build_object('state','not_verified');END IF;
 UPDATE ravdic_shared_route_private.upload_items SET state='removed' WHERE user_id=p_owner AND batch_id=p_batch AND item_id=i.item_id;
 RETURN jsonb_build_object('state','gone');
END $f$;
CREATE FUNCTION public.ai_shared_upload_cleanup_finalize_v2(p_owner uuid,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.upload_batches%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;nr bigint;
BEGIN
 IF p_owner IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND batch_id=p_batch FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.state='cancelled' THEN RETURN jsonb_build_object('state','cancelled','revision',b.revision);END IF;
 IF b.state<>'cancelling' THEN RETURN jsonb_build_object('state','conflict');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=b.chat_id FOR UPDATE;
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM b.revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF NOT ravdic_shared_route_private.bucket_unversioned() OR ravdic_shared_route_private.upload_batch_has_objects(p_owner,p_batch) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch AND state NOT IN('pending','removed')) THEN RETURN jsonb_build_object('state','cancelling');END IF;
 nr:=b.revision+1;DELETE FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch;
 UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=p_owner AND chat_id=b.chat_id;
 UPDATE ravdic_shared_route_private.upload_batches SET state='cancelled',revision=nr WHERE user_id=p_owner AND batch_id=p_batch;
 RETURN jsonb_build_object('state','cancelled','revision',nr);
END $f$;
CREATE FUNCTION public.ai_shared_research_cancel_v2(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_request uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE;b ravdic_shared_route_private.research_bindings%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;j public.research_jobs%ROWTYPE;nr bigint;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=p_chat AND request_id=p_request FOR UPDATE;
 SELECT * INTO b FROM ravdic_shared_route_private.research_bindings WHERE user_id=p_owner AND chat_id=p_chat AND turn_request=p_request FOR UPDATE;
 IF t.request_id IS NULL OR b.turn_request IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state NOT IN('research_pending','prepared') THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision));END IF;
 IF t.claim_id IS NOT NULL THEN RETURN jsonb_build_object('state','conflict');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM t.prepared_revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF b.job_id IS NOT NULL THEN
  SELECT * INTO j FROM public.research_jobs WHERE id=b.job_id AND user_id=p_owner AND chat_id=p_chat FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('state','conflict');END IF;
  IF j.status IN('queued','running') THEN
   IF t.state<>'research_pending' THEN RETURN jsonb_build_object('state','conflict');END IF;
   UPDATE public.research_jobs SET status='cancelled',lease_until=NULL,error='Research cancelled by owner',updated_at=clock_timestamp() WHERE id=j.id;
  END IF;
  IF EXISTS(SELECT 1 FROM public.research_calls WHERE job_id=j.id AND status IN('requested','unknown')) THEN RETURN jsonb_build_object('state','cancellation_pending','researchId',j.id,'revision',t.prepared_revision);END IF;
  IF j.status='unknown' THEN
   IF t.state<>'research_pending' THEN RETURN jsonb_build_object('state','conflict');END IF;
   UPDATE public.research_jobs SET status='cancelled',lease_until=NULL,error='Research cancelled after receipt reconciliation',updated_at=clock_timestamp() WHERE id=j.id;
  END IF;
 END IF;
 nr:=h.revision+1;
 UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=p_owner AND chat_id=p_chat;
 UPDATE ravdic_shared_route_private.turns SET state='cancelled',settled_revision=nr WHERE user_id=p_owner AND request_id=p_request;
 RETURN jsonb_build_object('state','cancelled','revision',nr);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_upload_for_chat_v2(uuid,uuid),public.ai_shared_upload_cancel_prepare_v2(uuid,uuid,boolean),public.ai_shared_upload_cleanup_plan_v2(uuid,uuid),public.ai_shared_upload_cleanup_ack_v2(uuid,uuid,text,boolean),public.ai_shared_upload_cleanup_finalize_v2(uuid,uuid),public.ai_shared_research_cancel_v2(uuid,uuid,text,uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_upload_for_chat_v2(uuid,uuid) OWNER TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_upload_cancel_prepare_v2(uuid,uuid,boolean) OWNER TO ravdic_shared_writer;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION public.ai_shared_upload_for_chat_v2(uuid,uuid),public.ai_shared_upload_cancel_prepare_v2(uuid,uuid,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_upload_cleanup_plan_v2(uuid,uuid),public.ai_shared_upload_cleanup_ack_v2(uuid,uuid,text,boolean),public.ai_shared_upload_cleanup_finalize_v2(uuid,uuid),public.ai_shared_research_cancel_v2(uuid,uuid,text,uuid,uuid,boolean) TO service_role;
COMMIT;
