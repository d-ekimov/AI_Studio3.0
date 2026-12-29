-- Isolated combined test after turn fixture and guarded deletion fixture.
DO $guard$ BEGIN IF current_database()<>'ravdic_lossless_bridge_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable fixture required';END IF;END $guard$;
CREATE OR REPLACE FUNCTION shared_fixture.prepare_turn(p_owner uuid,p_chat uuid,p_revision bigint,p_request uuid,p_message uuid,p_text text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t shared_fixture.turns%ROWTYPE;h text;ctx text;v jsonb;rev bigint;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','confirmation_required');END IF;
 IF p_chat IS NULL OR p_revision IS NULL OR p_revision<1 OR p_request IS NULL OR p_message IS NULL OR p_text IS NULL OR length(btrim(p_text))=0 OR length(p_text)>12000 THEN RETURN jsonb_build_object('state','invalid');END IF;
 h:=encode(sha256(convert_to(jsonb_build_object('chat',p_chat,'revision',p_revision,'message',p_message,'text',p_text)::text,'UTF8')),'hex');
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 IF EXISTS(SELECT 1 FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat AND deleted) THEN RETURN jsonb_build_object('state','blocked_tombstone');END IF;
 IF shared_fixture.is_deleting(p_chat) THEN RETURN jsonb_build_object('state','deleting');END IF;
 SELECT * INTO t FROM shared_fixture.turns WHERE owner_id=p_owner AND request_id=p_request;
 IF FOUND THEN IF t.chat_id=p_chat AND t.request_hash=h THEN RETURN jsonb_build_object('state','replay','turnState',t.state);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 IF EXISTS(SELECT 1 FROM shared_fixture.turns WHERE owner_id=p_owner AND chat_id=p_chat AND state IN('prepared','dispatched','unknown','needs_reconcile')) THEN RETURN jsonb_build_object('state','busy');END IF;
 v:=shared_fixture.mutate(p_owner,p_chat,p_revision,p_request,'append_user',p_text,p_message);
 IF v->>'state'<>'updated' THEN RETURN v;END IF;
 rev:=(v->>'revision')::bigint;ctx:=shared_fixture.context_hash(p_owner,p_chat);
 IF ctx IS NULL THEN RAISE EXCEPTION 'context not validated; user-message mutation rolls back';END IF;
 INSERT INTO shared_fixture.turns(owner_id,request_id,chat_id,user_message_id,request_hash,context_hash,after_user_revision,state) VALUES(p_owner,p_request,p_chat,p_message,h,ctx,rev,'prepared');
 RETURN jsonb_build_object('state','prepared','revision',rev);
END $f$;
CREATE OR REPLACE FUNCTION shared_fixture.claim_turn(p_owner uuid,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t shared_fixture.turns%ROWTYPE;rev shared_fixture.revisions%ROWTYPE;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 IF EXISTS(SELECT 1 FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat AND deleted) THEN RETURN jsonb_build_object('state','blocked_tombstone','dispatch',false);END IF;
 IF shared_fixture.is_deleting(p_chat) THEN RETURN jsonb_build_object('state','deleting','dispatch',false);END IF;
 SELECT * INTO t FROM shared_fixture.turns WHERE owner_id=p_owner AND chat_id=p_chat AND request_id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state<>'prepared' THEN RETURN jsonb_build_object('state',t.state,'dispatch',false);END IF;
 SELECT * INTO rev FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR rev.deleted OR rev.revision<>t.after_user_revision OR shared_fixture.context_hash(p_owner,p_chat) IS DISTINCT FROM t.context_hash THEN
  UPDATE shared_fixture.turns SET state='cancelled' WHERE owner_id=p_owner AND request_id=p_request;RETURN jsonb_build_object('state','stale','dispatch',false);
 END IF;
 UPDATE shared_fixture.turns SET state='dispatched' WHERE owner_id=p_owner AND request_id=p_request;
 INSERT INTO shared_fixture.fake_dispatch_claims VALUES(p_owner,p_request);
 RETURN jsonb_build_object('state','claimed','dispatch',true);
END $f$;
CREATE OR REPLACE FUNCTION shared_fixture.settle_turn(p_owner uuid,p_chat uuid,p_request uuid,p_receipt text,p_assistant uuid,p_reply text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t shared_fixture.turns%ROWTYPE;rev shared_fixture.revisions%ROWTYPE;d text;stamp timestamptz;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF p_receipt IS NULL OR length(p_receipt) NOT BETWEEN 1 AND 120 OR p_assistant IS NULL OR p_reply IS NULL OR length(btrim(p_reply))=0 OR length(p_reply)>100000 THEN RETURN jsonb_build_object('state','invalid');END IF;
 d:=encode(sha256(convert_to(jsonb_build_object('request',p_request,'receipt',p_receipt,'assistant',p_assistant,'content',p_reply)::text,'UTF8')),'hex');
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO t FROM shared_fixture.turns WHERE owner_id=p_owner AND chat_id=p_chat AND request_id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF EXISTS(SELECT 1 FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat AND deleted) THEN IF t.state='settled' AND t.receipt_hash=d THEN RETURN jsonb_build_object('state','deleted_receipt_retained');END IF;RETURN jsonb_build_object('state','blocked_tombstone');END IF;
 IF shared_fixture.is_deleting(p_chat) THEN RETURN jsonb_build_object('state','deleting');END IF;
 IF t.state IN('settled','needs_reconcile') THEN IF t.receipt_hash=d THEN RETURN jsonb_build_object('state',CASE WHEN t.state='settled' THEN 'replay' ELSE 'needs_reconcile' END);END IF;RETURN jsonb_build_object('state','receipt_conflict');END IF;
 IF t.state NOT IN('dispatched','unknown') OR NOT EXISTS(SELECT 1 FROM shared_fixture.fake_dispatch_claims WHERE owner_id=p_owner AND request_id=p_request) THEN RETURN jsonb_build_object('state','not_dispatched');END IF;
 SELECT * INTO rev FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR rev.deleted OR rev.revision<>t.after_user_revision OR NOT shared_fixture.mode_allowed(p_owner,'canonical') OR shared_fixture.context_hash(p_owner,p_chat) IS DISTINCT FROM t.context_hash THEN
  UPDATE shared_fixture.turns SET state='needs_reconcile',assistant_id=p_assistant,receipt_hash=d,pending_text=p_reply WHERE owner_id=p_owner AND request_id=p_request;
  RETURN jsonb_build_object('state','needs_reconcile');
 END IF;
 stamp:=greatest(clock_timestamp(),coalesce((SELECT max(created_at) FROM envelope_fixture.ai_messages WHERE chat_id=p_chat),'-infinity'::timestamptz)+interval '1 microsecond');
 BEGIN
  INSERT INTO envelope_fixture.ai_messages(id,chat_id,role,content,created_at,attachments,research_job_id,citations) VALUES(p_assistant,p_chat,'assistant',p_reply,stamp,'[]',NULL,'[]');
 EXCEPTION WHEN unique_violation THEN
  UPDATE shared_fixture.turns SET state='needs_reconcile',assistant_id=p_assistant,receipt_hash=d,pending_text=p_reply WHERE owner_id=p_owner AND request_id=p_request;
  RETURN jsonb_build_object('state','needs_reconcile');
 END;
 UPDATE shared_fixture.turns SET state='settled',assistant_id=p_assistant,receipt_hash=d,pending_text=NULL WHERE owner_id=p_owner AND request_id=p_request;
 RETURN jsonb_build_object('state','settled');
END $f$;
CREATE FUNCTION shared_fixture.sync_head(p_owner uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE r shared_fixture.revisions%ROWTYPE;BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 SELECT * INTO r FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 RETURN jsonb_build_object('state',CASE WHEN r.deleted THEN 'deleted' WHEN shared_fixture.is_deleting(p_chat) THEN 'deleting' ELSE 'ready' END,'revision',r.revision);
END $f$;
ALTER FUNCTION shared_fixture.sync_head(uuid,uuid) OWNER TO shared_executor;
REVOKE ALL ON FUNCTION shared_fixture.sync_head(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.sync_head(uuid,uuid) TO legacy_client;
-- The obsolete upload path must also fail before orphaning a file in canonical mode.
GRANT INSERT ON envelope_fixture.storage_objects TO legacy_client,shared_delete_executor;
CREATE POLICY legacy_storage_upload ON envelope_fixture.storage_objects FOR INSERT TO legacy_client WITH CHECK(bucket_id='chat-attachments' AND split_part(name,'/',1)=(SELECT envelope_fixture.uid())::text AND split_part(name,'/',2)='chat' AND EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id::text=split_part(name,'/',3) AND c.user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(c.user_id,'legacy')));
CREATE POLICY canonical_fixture_upload ON envelope_fixture.storage_objects FOR INSERT TO shared_delete_executor WITH CHECK(bucket_id='chat-attachments' AND split_part(name,'/',1)=(SELECT envelope_fixture.uid())::text AND split_part(name,'/',2)='chat' AND EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id::text=split_part(name,'/',3) AND c.user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(c.user_id,'canonical')));
-- Synthetic object metadata only. In production the exact check must precede the real Storage API call,
-- with an upload intent and absence/reconciliation if acknowledgement is lost.
CREATE FUNCTION shared_fixture.fixture_late_upload(p_owner uuid,p_chat uuid,p_request uuid,p_name text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t shared_fixture.turns%ROWTYPE;r shared_fixture.revisions%ROWTYPE;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO r FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat;
 IF NOT FOUND OR r.deleted OR shared_fixture.is_deleting(p_chat) THEN RETURN jsonb_build_object('state','blocked');END IF;
 SELECT * INTO t FROM shared_fixture.turns WHERE owner_id=p_owner AND chat_id=p_chat AND request_id=p_request;
 IF NOT FOUND OR t.state<>'dispatched' OR t.after_user_revision<>r.revision THEN RETURN jsonb_build_object('state','not_active');END IF;
 IF p_name IS NULL OR array_length(string_to_array(p_name,'/'),1)<>4 OR split_part(p_name,'/',1) IS DISTINCT FROM p_owner::text OR split_part(p_name,'/',2)<>'chat' OR split_part(p_name,'/',3) IS DISTINCT FROM p_chat::text OR split_part(p_name,'/',4) IN('','.','..') THEN RETURN jsonb_build_object('state','path_denied');END IF;
 BEGIN INSERT INTO envelope_fixture.storage_objects VALUES('chat-attachments',p_name,'{"size":12,"mimetype":"image/png"}');EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('state','path_conflict');END;
 RETURN jsonb_build_object('state','uploaded');
END $f$;
ALTER FUNCTION shared_fixture.fixture_late_upload(uuid,uuid,uuid,text) OWNER TO shared_delete_executor;
REVOKE ALL ON FUNCTION shared_fixture.fixture_late_upload(uuid,uuid,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.fixture_late_upload(uuid,uuid,uuid,text) TO fixture_turn_worker;
-- Active synthetic generation versus second-device delete, stale cached reconnect
-- and delayed response/object. Do not copy any of this into a live DB.
INSERT INTO envelope_fixture.ai_chats VALUES('20000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000001','Combined fixture','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z');
INSERT INTO envelope_fixture.storage_objects VALUES('chat-attachments','10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000031/initial.png','{"size":10,"mimetype":"image/png"}');
SET ROLE legacy_client;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';r uuid:='70000000-0000-4000-8000-000000000071';m uuid:='60000000-0000-4000-8000-000000000071';d uuid:='70000000-0000-4000-8000-000000000072';BEGIN
 IF shared_fixture.prepare_turn(a,c,1,r,m,'Combined synthetic user message',true)->>'state'<>'prepared' THEN RAISE EXCEPTION 'initial prepare';END IF;
 IF shared_fixture.prepare_delete(a,c,2,d,true)->>'state'<>'turn_pending' THEN RAISE EXCEPTION 'deletion during prepared generation';END IF;
END $t$;
RESET ROLE;
SET ROLE fixture_turn_worker;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';r uuid:='70000000-0000-4000-8000-000000000071';BEGIN
 IF shared_fixture.claim_turn(a,c,r)->>'state'<>'claimed' THEN RAISE EXCEPTION 'worker claim';END IF;
 IF shared_fixture.fixture_late_upload(a,c,r,a::text||'/chat/'||c::text||'/result.png')->>'state'<>'uploaded' THEN RAISE EXCEPTION 'authorized synthetic result object refused';END IF;
 IF shared_fixture.unknown_turn(a,c,r)->>'state'<>'unknown' THEN RAISE EXCEPTION 'unknown receipt';END IF;
END $t$;
RESET ROLE;
SET ROLE legacy_client;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';r uuid:='70000000-0000-4000-8000-000000000071';m uuid:='60000000-0000-4000-8000-000000000071';d uuid:='70000000-0000-4000-8000-000000000072';n integer;BEGIN
 IF shared_fixture.prepare_delete(a,c,2,d,true)->>'state'<>'turn_pending' THEN RAISE EXCEPTION 'deletion while receipt unknown allowed';END IF;
 IF shared_fixture.prepare_turn(a,c,1,r,m,'Combined synthetic user message',true)->>'state'<>'replay' THEN RAISE EXCEPTION 'stale cache did not reconcile same request';END IF;
 IF shared_fixture.prepare_turn(a,c,2,'70000000-0000-4000-8000-000000000073','60000000-0000-4000-8000-000000000073','Duplicate pending',true)->>'state'<>'busy' THEN RAISE EXCEPTION 'second generation allowed';END IF;
 DELETE FROM envelope_fixture.storage_objects WHERE bucket_id='chat-attachments' AND name=a::text||'/chat/'||c::text||'/initial.png';GET DIAGNOSTICS n=ROW_COUNT;IF n<>0 THEN RAISE EXCEPTION 'old client storage delete escaped active turn';END IF;
END $t$;
RESET ROLE;
SET ROLE fixture_turn_worker;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';r uuid:='70000000-0000-4000-8000-000000000071';m uuid:='60000000-0000-4000-8000-000000000072';BEGIN
 IF shared_fixture.claim_turn(a,c,r)->>'dispatch'<>'false' THEN RAISE EXCEPTION 'unknown retried';END IF;
 IF shared_fixture.settle_turn(a,c,r,'combined-synthetic-receipt',m,'Combined synthetic answer')->>'state'<>'settled' THEN RAISE EXCEPTION 'safe receipt reconciliation';END IF;
END $t$;
RESET ROLE;
SET ROLE legacy_client;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';d uuid:='70000000-0000-4000-8000-000000000072';v jsonb;BEGIN
 v:=shared_fixture.prepare_delete(a,c,3,d,true);
 IF v->>'state'<>'deleting' OR v->>'objects'<>'2' THEN RAISE EXCEPTION 'confirmed deletion plan after drain %',v;END IF;
 IF shared_fixture.sync_head(a,c)->>'state'<>'deleting' THEN RAISE EXCEPTION 'reconnect cannot see pending deletion';END IF;
 BEGIN INSERT INTO envelope_fixture.storage_objects VALUES('chat-attachments',a::text||'/chat/'||c::text||'/obsolete.png','{"size":1,"mimetype":"image/png"}');RAISE EXCEPTION 'obsolete upload allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
SET ROLE fixture_turn_worker;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';r uuid:='70000000-0000-4000-8000-000000000071';BEGIN
 IF shared_fixture.fixture_late_upload(a,c,r,a::text||'/chat/'||c::text||'/late.png')->>'state'<>'blocked' THEN RAISE EXCEPTION 'late upload during delete';END IF;
END $t$;
RESET ROLE;
SET ROLE fixture_storage_worker;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';d uuid:='70000000-0000-4000-8000-000000000072';BEGIN
 IF shared_fixture.worker_remove(a,c,d,a::text||'/chat/'||c::text||'/initial.png')->>'state'<>'removed' THEN RAISE EXCEPTION 'first removal';END IF;
END $t$;
RESET ROLE;
DELETE FROM envelope_fixture.storage_objects WHERE name='10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000031/result.png';
SET ROLE fixture_storage_worker;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';d uuid:='70000000-0000-4000-8000-000000000072';BEGIN
 IF shared_fixture.worker_remove(a,c,d,a::text||'/chat/'||c::text||'/result.png')->>'state'<>'already_absent' THEN RAISE EXCEPTION 'lost file acknowledgment';END IF;
END $t$;
RESET ROLE;
SET ROLE legacy_client;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';r uuid:='70000000-0000-4000-8000-000000000071';m uuid:='60000000-0000-4000-8000-000000000071';d uuid:='70000000-0000-4000-8000-000000000072';BEGIN
 IF shared_fixture.finish_delete(a,c,d)->>'state'<>'deleted' THEN RAISE EXCEPTION 'final delete failed';END IF;
 IF shared_fixture.finish_delete(a,c,d)->>'state'<>'replay' OR shared_fixture.sync_head(a,c)->>'state'<>'deleted' THEN RAISE EXCEPTION 'stale reconnect lacks tombstone';END IF;
 IF shared_fixture.prepare_turn(a,c,1,r,m,'Combined synthetic user message',true)->>'state'<>'blocked_tombstone' THEN RAISE EXCEPTION 'stale cache revived turn';END IF;
 IF shared_fixture.prepare_turn(a,c,1,'70000000-0000-4000-8000-000000000074','60000000-0000-4000-8000-000000000074','Stale chat',true)->>'state'<>'blocked_tombstone' THEN RAISE EXCEPTION 'new stale turn resurrected';END IF;
END $t$;
RESET ROLE;
SET ROLE fixture_turn_worker;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000031';r uuid:='70000000-0000-4000-8000-000000000071';m uuid:='60000000-0000-4000-8000-000000000072';BEGIN
 IF shared_fixture.claim_turn(a,c,r)->>'dispatch'<>'false' OR shared_fixture.settle_turn(a,c,r,'combined-synthetic-receipt',m,'Combined synthetic answer')->>'state'<>'deleted_receipt_retained' OR shared_fixture.fixture_late_upload(a,c,r,a::text||'/chat/'||c::text||'/late.png')->>'state'<>'blocked' THEN RAISE EXCEPTION 'late provider result or upload resurrected';END IF;
END $t$;
RESET ROLE;
DO $t$ DECLARE c uuid:='20000000-0000-4000-8000-000000000031';r uuid:='70000000-0000-4000-8000-000000000071';BEGIN
 IF EXISTS(SELECT 1 FROM envelope_fixture.ai_chats WHERE id=c) OR EXISTS(SELECT 1 FROM envelope_fixture.ai_messages WHERE chat_id=c) OR EXISTS(SELECT 1 FROM envelope_fixture.storage_objects WHERE name LIKE '%/20000000-0000-4000-8000-000000000031/%') OR EXISTS(SELECT 1 FROM shared_fixture.deletion_files WHERE chat_id=c) OR NOT EXISTS(SELECT 1 FROM shared_fixture.revisions WHERE chat_id=c AND deleted) OR (SELECT count(*) FROM shared_fixture.fake_dispatch_claims WHERE request_id=r)<>1 OR NOT EXISTS(SELECT 1 FROM shared_fixture.turns WHERE request_id=r AND state='settled' AND receipt_hash IS NOT NULL AND pending_text IS NULL) OR NOT EXISTS(SELECT 1 FROM envelope_fixture.storage_objects WHERE name='10000000-0000-4000-8000-000000000002/chat/20000000-0000-4000-8000-000000000022/foreign.png') THEN RAISE EXCEPTION 'late deletion isolation/receipt invariant';END IF;
 RAISE NOTICE 'SHARED_TURN_DELETE_RECONNECT_PASS pending/unknown deletion blocked, one claim, receipt retained, tombstone, late result/file blocked, unrelated object intact';
END $t$;
