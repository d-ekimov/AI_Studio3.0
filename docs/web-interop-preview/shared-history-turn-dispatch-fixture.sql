-- Synthetic native rehearsal only: no provider or payment requests.
DO $guard$ BEGIN IF current_database()<>'ravdic_lossless_bridge_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable fixture required';END IF;END $guard$;
CREATE ROLE fixture_turn_worker NOLOGIN;
GRANT USAGE ON SCHEMA shared_fixture TO fixture_turn_worker;
CREATE TABLE shared_fixture.turns(
 owner_id uuid NOT NULL,request_id uuid NOT NULL,chat_id uuid NOT NULL,user_message_id uuid NOT NULL,
 request_hash text NOT NULL,context_hash text NOT NULL,after_user_revision bigint NOT NULL,
 state text NOT NULL CHECK(state IN('prepared','dispatched','unknown','settled','cancelled','needs_reconcile')),
 assistant_id uuid,receipt_hash text,pending_text text,
 PRIMARY KEY(owner_id,request_id)
);
CREATE UNIQUE INDEX one_active_turn ON shared_fixture.turns(owner_id,chat_id) WHERE state IN('prepared','dispatched','unknown','needs_reconcile');
-- This table counts synthetic claims ONLY, not actual external requests.
CREATE TABLE shared_fixture.fake_dispatch_claims(owner_id uuid NOT NULL,request_id uuid NOT NULL,PRIMARY KEY(owner_id,request_id));
ALTER TABLE shared_fixture.turns ENABLE ROW LEVEL SECURITY;
ALTER TABLE shared_fixture.fake_dispatch_claims ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_turn_executor ON shared_fixture.turns FOR ALL TO shared_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
CREATE POLICY own_fake_claim ON shared_fixture.fake_dispatch_claims FOR ALL TO shared_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
GRANT SELECT,INSERT,UPDATE ON shared_fixture.turns TO shared_executor;
GRANT SELECT,INSERT ON shared_fixture.fake_dispatch_claims TO shared_executor;
REVOKE ALL ON shared_fixture.turns,shared_fixture.fake_dispatch_claims FROM PUBLIC;
CREATE FUNCTION shared_fixture.context_hash(p_owner uuid,p_chat uuid) RETURNS text LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
DECLARE v jsonb;BEGIN
 v:=envelope_fixture.read_v2(p_owner,p_chat);
 IF v->>'state'<>'ready' THEN RETURN NULL;END IF;
 RETURN encode(sha256(convert_to(v::text,'UTF8')),'hex');
END $f$;
REVOKE ALL ON FUNCTION shared_fixture.context_hash(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.context_hash(uuid,uuid) TO shared_executor;
-- In production prepare must also reserve verified provider/user budget before actual dispatch.
-- This fixture only protects common chat context and message identity, no funds involved.
CREATE FUNCTION shared_fixture.prepare_turn(p_owner uuid,p_chat uuid,p_revision bigint,p_request uuid,p_message uuid,p_text text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t shared_fixture.turns%ROWTYPE;h text;ctx text;v jsonb;rev bigint;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','confirmation_required');END IF;
 IF p_chat IS NULL OR p_revision IS NULL OR p_revision<1 OR p_request IS NULL OR p_message IS NULL OR p_text IS NULL OR length(btrim(p_text))=0 OR length(p_text)>12000 THEN RETURN jsonb_build_object('state','invalid');END IF;
 h:=encode(sha256(convert_to(jsonb_build_object('chat',p_chat,'revision',p_revision,'message',p_message,'text',p_text)::text,'UTF8')),'hex');
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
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
ALTER FUNCTION shared_fixture.prepare_turn(uuid,uuid,bigint,uuid,uuid,text,boolean) OWNER TO shared_executor;
REVOKE ALL ON FUNCTION shared_fixture.prepare_turn(uuid,uuid,bigint,uuid,uuid,text,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.prepare_turn(uuid,uuid,bigint,uuid,uuid,text,boolean) TO legacy_client;
CREATE FUNCTION shared_fixture.claim_turn(p_owner uuid,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t shared_fixture.turns%ROWTYPE;rev shared_fixture.revisions%ROWTYPE;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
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
ALTER FUNCTION shared_fixture.claim_turn(uuid,uuid,uuid) OWNER TO shared_executor;
REVOKE ALL ON FUNCTION shared_fixture.claim_turn(uuid,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.claim_turn(uuid,uuid,uuid) TO fixture_turn_worker;
CREATE FUNCTION shared_fixture.unknown_turn(p_owner uuid,p_chat uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t shared_fixture.turns%ROWTYPE;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO t FROM shared_fixture.turns WHERE owner_id=p_owner AND chat_id=p_chat AND request_id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='dispatched' THEN UPDATE shared_fixture.turns SET state='unknown' WHERE owner_id=p_owner AND request_id=p_request;RETURN jsonb_build_object('state','unknown');END IF;
 RETURN jsonb_build_object('state',t.state);
END $f$;
ALTER FUNCTION shared_fixture.unknown_turn(uuid,uuid,uuid) OWNER TO shared_executor;
REVOKE ALL ON FUNCTION shared_fixture.unknown_turn(uuid,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.unknown_turn(uuid,uuid,uuid) TO fixture_turn_worker;
-- The fixture worker provides a synthetic receipt, not a real provider response or verified money record.
-- If source revision changed after dispatch, preserve the synthetic result privately for reconciliation;
-- never silently append against a different context, retry provider or drop a paid answer in the real design.
CREATE FUNCTION shared_fixture.settle_turn(p_owner uuid,p_chat uuid,p_request uuid,p_receipt text,p_assistant uuid,p_reply text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t shared_fixture.turns%ROWTYPE;rev shared_fixture.revisions%ROWTYPE;d text;stamp timestamptz;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF p_receipt IS NULL OR length(p_receipt) NOT BETWEEN 1 AND 120 OR p_assistant IS NULL OR p_reply IS NULL OR length(btrim(p_reply))=0 OR length(p_reply)>100000 THEN RETURN jsonb_build_object('state','invalid');END IF;
 d:=encode(sha256(convert_to(jsonb_build_object('request',p_request,'receipt',p_receipt,'assistant',p_assistant,'content',p_reply)::text,'UTF8')),'hex');
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO t FROM shared_fixture.turns WHERE owner_id=p_owner AND chat_id=p_chat AND request_id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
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
ALTER FUNCTION shared_fixture.settle_turn(uuid,uuid,uuid,text,uuid,text) OWNER TO shared_executor;
REVOKE ALL ON FUNCTION shared_fixture.settle_turn(uuid,uuid,uuid,text,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.settle_turn(uuid,uuid,uuid,text,uuid,text) TO fixture_turn_worker;
INSERT INTO envelope_fixture.ai_chats VALUES
('20000000-0000-4000-8000-000000000027','10000000-0000-4000-8000-000000000001','Turn fixture','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z'),
('20000000-0000-4000-8000-000000000028','10000000-0000-4000-8000-000000000001','Stale turn','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z'),
('20000000-0000-4000-8000-000000000029','10000000-0000-4000-8000-000000000001','Late reply','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z'),
('20000000-0000-4000-8000-000000000030','10000000-0000-4000-8000-000000000001','Race turns','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z');
SET ROLE legacy_client;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000027';r uuid:='70000000-0000-4000-8000-000000000051';m uuid:='60000000-0000-4000-8000-000000000051';BEGIN
 IF has_table_privilege(current_user,'shared_fixture.turns','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege(current_user,'shared_fixture.claim_turn(uuid,uuid,uuid)','EXECUTE') OR has_function_privilege(current_user,'shared_fixture.settle_turn(uuid,uuid,uuid,text,uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'provider worker access leaked';END IF;
 IF shared_fixture.prepare_turn(a,c,1,r,m,'Synthetic question',false)->>'state'<>'confirmation_required' THEN RAISE EXCEPTION 'turn confirmation missing';END IF;
 IF shared_fixture.prepare_turn(a,c,1,r,m,'Synthetic question',true)->>'state'<>'prepared' THEN RAISE EXCEPTION 'prepare failed';END IF;
 IF shared_fixture.prepare_turn(a,c,1,r,m,'Synthetic question',true)->>'state'<>'replay' OR shared_fixture.prepare_turn(a,c,1,r,m,'Different text',true)->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'request binding';END IF;
 IF shared_fixture.prepare_turn(a,c,2,'70000000-0000-4000-8000-000000000052','60000000-0000-4000-8000-000000000052','Second device',true)->>'state'<>'busy' THEN RAISE EXCEPTION 'parallel dispatch allowed';END IF;
 IF (SELECT count(*) FROM envelope_fixture.ai_messages WHERE chat_id=c)<>1 THEN RAISE EXCEPTION 'user message duplicate';END IF;
END $t$;
RESET ROLE;
SET ROLE fixture_turn_worker;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000027';r uuid:='70000000-0000-4000-8000-000000000051';m uuid:='60000000-0000-4000-8000-000000000053';BEGIN
 IF shared_fixture.claim_turn(a,c,r)->>'state'<>'claimed' THEN RAISE EXCEPTION 'claim failed';END IF;
 IF shared_fixture.claim_turn(a,c,r)->>'dispatch'<>'false' THEN RAISE EXCEPTION 'duplicate claim';END IF;
 IF shared_fixture.unknown_turn(a,c,r)->>'state'<>'unknown' OR shared_fixture.claim_turn(a,c,r)->>'dispatch'<>'false' THEN RAISE EXCEPTION 'unknown retry not blocked';END IF;
 IF shared_fixture.settle_turn(a,c,r,'synthetic-receipt',m,'Synthetic answer')->>'state'<>'settled' THEN RAISE EXCEPTION 'settle failed';END IF;
 IF shared_fixture.settle_turn(a,c,r,'synthetic-receipt',m,'Synthetic answer')->>'state'<>'replay' OR shared_fixture.settle_turn(a,c,r,'other-receipt',m,'Changed answer')->>'state'<>'receipt_conflict' THEN RAISE EXCEPTION 'late receipt idempotence';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN IF (SELECT count(*) FROM envelope_fixture.ai_messages WHERE chat_id='20000000-0000-4000-8000-000000000027')<>2 OR (SELECT count(*) FROM shared_fixture.fake_dispatch_claims WHERE request_id='70000000-0000-4000-8000-000000000051')<>1 THEN RAISE EXCEPTION 'duplicate source or dispatch';END IF;END $t$;
SET ROLE legacy_client;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000028';BEGIN
 IF shared_fixture.prepare_turn(a,c,1,'70000000-0000-4000-8000-000000000054','60000000-0000-4000-8000-000000000054','Before stale',true)->>'state'<>'prepared' THEN RAISE EXCEPTION 'prepare stale test';END IF;
 IF shared_fixture.mutate(a,c,2,'70000000-0000-4000-8000-000000000055','rename','Changed context',NULL)->>'state'<>'updated' THEN RAISE EXCEPTION 'context change test';END IF;
END $t$;
RESET ROLE;
SET ROLE fixture_turn_worker;
DO $t$ BEGIN IF shared_fixture.claim_turn('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000028','70000000-0000-4000-8000-000000000054')->>'state'<>'stale' THEN RAISE EXCEPTION 'stale context dispatched';END IF;END $t$;
RESET ROLE;
SET ROLE legacy_client;
DO $t$ BEGIN IF shared_fixture.prepare_turn('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000029',1,'70000000-0000-4000-8000-000000000056','60000000-0000-4000-8000-000000000056','Before late reply',true)->>'state'<>'prepared' THEN RAISE EXCEPTION 'prepare late test';END IF;END $t$;
RESET ROLE;
SET ROLE fixture_turn_worker;
DO $t$ BEGIN IF shared_fixture.claim_turn('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000029','70000000-0000-4000-8000-000000000056')->>'state'<>'claimed' THEN RAISE EXCEPTION 'claim late test';END IF;END $t$;
RESET ROLE;
SET ROLE legacy_client;
DO $t$ BEGIN IF shared_fixture.mutate('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000029',2,'70000000-0000-4000-8000-000000000057','rename','Changed during dispatch',NULL)->>'state'<>'updated' THEN RAISE EXCEPTION 'amid dispatch change test';END IF;END $t$;
RESET ROLE;
SET ROLE fixture_turn_worker;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000029';r uuid:='70000000-0000-4000-8000-000000000056';m uuid:='60000000-0000-4000-8000-000000000057';BEGIN
 IF shared_fixture.settle_turn(a,c,r,'late-fixture',m,'Preserve late synthetic answer')->>'state'<>'needs_reconcile' OR shared_fixture.claim_turn(a,c,r)->>'dispatch'<>'false' THEN RAISE EXCEPTION 'late result mishandled';END IF;
END $t$;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
DO $t$ BEGIN IF (shared_fixture.claim_turn('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000029','70000000-0000-4000-8000-000000000056')->>'state')<>'not_enabled' THEN RAISE EXCEPTION 'foreign worker access';END IF;END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF EXISTS(SELECT 1 FROM shared_fixture.fake_dispatch_claims WHERE request_id='70000000-0000-4000-8000-000000000054') OR (SELECT state FROM shared_fixture.turns WHERE request_id='70000000-0000-4000-8000-000000000054')<>'cancelled' OR NOT EXISTS(SELECT 1 FROM shared_fixture.turns WHERE request_id='70000000-0000-4000-8000-000000000056' AND state='needs_reconcile' AND pending_text='Preserve late synthetic answer') OR (SELECT count(*) FROM envelope_fixture.ai_messages WHERE chat_id='20000000-0000-4000-8000-000000000029')<>1 THEN RAISE EXCEPTION 'stale or late receipt integrity';END IF;
 RAISE NOTICE 'SHARED_TURN_DISPATCH_PASS exact context, one user message, one claim, unknown no retry, receipt replay, stale context refusal, late result retained';
END $t$;
