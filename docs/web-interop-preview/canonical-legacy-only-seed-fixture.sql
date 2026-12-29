-- Disposable native PostgreSQL rehearsal only. No production DDL or user data.
DO $guard$ BEGIN IF current_database()<>'ravdic_lossless_bridge_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable fixture required'; END IF; END $guard$;
CREATE SCHEMA canonical_fixture;
CREATE ROLE canonical_executor NOLOGIN;
GRANT envelope_reader TO canonical_executor;
REVOKE ALL ON SCHEMA canonical_fixture FROM PUBLIC;
GRANT USAGE ON SCHEMA canonical_fixture TO envelope_reader,canonical_executor;
CREATE TABLE canonical_fixture.records(
 owner_id uuid NOT NULL, chat_id uuid NOT NULL, revision bigint NOT NULL CHECK(revision>0), deleted boolean NOT NULL DEFAULT false,
 envelope jsonb, source_digest text,
 PRIMARY KEY(owner_id,chat_id),
 CHECK((deleted AND envelope IS NULL AND source_digest IS NULL) OR (NOT deleted AND envelope IS NOT NULL AND source_digest ~ '^[0-9a-f]{64}$'))
);
CREATE TABLE canonical_fixture.receipts(
 owner_id uuid NOT NULL, mutation_id uuid NOT NULL, chat_id uuid NOT NULL, kind text NOT NULL CHECK(kind IN('seed','append','delete')),
 request_digest text NOT NULL CHECK(request_digest ~ '^[0-9a-f]{64}$'), result_revision bigint NOT NULL CHECK(result_revision>0),
 PRIMARY KEY(owner_id,mutation_id)
);
ALTER TABLE canonical_fixture.records ENABLE ROW LEVEL SECURITY;
ALTER TABLE canonical_fixture.receipts ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_reader ON canonical_fixture.records FOR SELECT TO envelope_reader USING(owner_id=(SELECT envelope_fixture.uid()));
CREATE POLICY own_executor ON canonical_fixture.records FOR ALL TO canonical_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
CREATE POLICY own_receipt ON canonical_fixture.receipts FOR ALL TO canonical_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
GRANT SELECT ON canonical_fixture.records TO envelope_reader;
GRANT SELECT,INSERT,UPDATE ON canonical_fixture.records TO canonical_executor;
GRANT SELECT,INSERT,DELETE ON canonical_fixture.receipts TO canonical_executor;
REVOKE ALL ON ALL TABLES IN SCHEMA canonical_fixture FROM PUBLIC;
-- Every source writer participating in this *fixture* must acquire this same per-owner/entity lock.
-- This is NOT a claim the old hosted clients already use it.
CREATE FUNCTION canonical_fixture.lock_entity(p_owner uuid,p_chat uuid) RETURNS void LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$
 SELECT pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_owner::text||':'||p_chat::text,20261229))
$f$;
REVOKE ALL ON FUNCTION canonical_fixture.lock_entity(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION canonical_fixture.lock_entity(uuid,uuid) TO canonical_executor;
-- Preserve legitimate empty legacy chats as empty envelopes instead of resurrecting or dropping them.
CREATE FUNCTION canonical_fixture.source(p_owner uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
DECLARE v jsonb;c envelope_fixture.ai_chats%ROWTYPE;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 v:=envelope_fixture.read_v2(p_owner,p_chat);
 IF v->>'state'='unsupported_content' THEN
  SELECT * INTO c FROM envelope_fixture.ai_chats WHERE id=p_chat AND user_id=p_owner;
  IF FOUND AND length(btrim(c.title)) BETWEEN 1 AND 200 AND length(c.title)<=200 AND length(btrim(c.model)) BETWEEN 1 AND 120 AND length(c.model)<=120
   AND NOT EXISTS(SELECT 1 FROM envelope_fixture.ai_messages WHERE chat_id=p_chat) THEN
   RETURN jsonb_build_object('state','ready','version',2,'readOnly',true,'chat',jsonb_build_object('id',c.id,'title',c.title,'model',c.model,'created_at',c.created_at,'updated_at',c.updated_at),'messages','[]'::jsonb);
  END IF;
 END IF;
 RETURN v;
END $f$;
REVOKE ALL ON FUNCTION canonical_fixture.source(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION canonical_fixture.source(uuid,uuid) TO envelope_reader,canonical_executor;
-- This stage handles legacy-only sources. Mapped, mobile-linked, ambiguous or tombstoned sources
-- deliberately remain for the existing strict bridge ticket/reconciliation path.
CREATE FUNCTION canonical_fixture.preview(p_owner uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
DECLARE v jsonb;existing canonical_fixture.records%ROWTYPE;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 SELECT * INTO existing FROM canonical_fixture.records WHERE owner_id=p_owner AND chat_id=p_chat;
 IF FOUND THEN RETURN jsonb_build_object('state',CASE WHEN existing.deleted THEN 'blocked_tombstone' ELSE 'already_seeded' END);END IF;
 IF NOT EXISTS(SELECT 1 FROM envelope_fixture.ai_chats WHERE user_id=p_owner AND id=p_chat) THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF EXISTS(SELECT 1 FROM envelope_fixture.ai_mobile_chat_records m WHERE m.user_id=p_owner AND (m.id=p_chat::text OR m.id='cloud-'||p_chat::text OR EXISTS(SELECT 1 FROM envelope_fixture.ai_sync_import_map i WHERE i.user_id=p_owner AND i.entity_kind='chat' AND i.local_id=m.id AND i.target_id=p_chat)) AND (m.deleted OR m.deleting)) THEN RETURN jsonb_build_object('state','blocked_tombstone');END IF;
 IF EXISTS(SELECT 1 FROM envelope_fixture.ai_mobile_chat_records m WHERE m.user_id=p_owner AND m.id IN(p_chat::text,'cloud-'||p_chat::text)) OR EXISTS(SELECT 1 FROM envelope_fixture.ai_sync_import_map i WHERE i.user_id=p_owner AND i.entity_kind='chat' AND i.target_id=p_chat) THEN RETURN jsonb_build_object('state','mapped_source_requires_review');END IF;
 v:=canonical_fixture.source(p_owner,p_chat);
 IF v->>'state'<>'ready' THEN RETURN jsonb_build_object('state','blocked_legacy','reason',v->>'state');END IF;
 RETURN jsonb_build_object('state','ready','legacyId',p_chat,'canonicalId',p_chat,'sourceDigest',encode(sha256(convert_to(v::text,'UTF8')),'hex'),'expectedRevision',0,'writesAuthorized',false);
END $f$;
REVOKE ALL ON FUNCTION canonical_fixture.preview(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION canonical_fixture.preview(uuid,uuid) TO envelope_reader,canonical_executor;
CREATE FUNCTION canonical_fixture.seed(p_owner uuid,p_ticket jsonb,p_mutation uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE cid uuid;actual jsonb;v jsonb;d text;old canonical_fixture.records%ROWTYPE;r canonical_fixture.receipts%ROWTYPE;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','confirmation_required');END IF;
 IF p_mutation IS NULL OR jsonb_typeof(p_ticket) IS DISTINCT FROM 'object' OR p_ticket->>'state' IS DISTINCT FROM 'ready' OR p_ticket->'writesAuthorized' IS DISTINCT FROM 'false'::jsonb OR coalesce(p_ticket->>'legacyId','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('state','invalid');END IF;
 cid:=(p_ticket->>'legacyId')::uuid;d:=encode(sha256(convert_to(p_ticket::text,'UTF8')),'hex');
 PERFORM canonical_fixture.lock_entity(p_owner,cid);
 SELECT * INTO old FROM canonical_fixture.records WHERE owner_id=p_owner AND chat_id=cid FOR UPDATE;
 IF FOUND AND old.deleted THEN RETURN jsonb_build_object('state','blocked_tombstone');END IF;
 SELECT * INTO r FROM canonical_fixture.receipts WHERE owner_id=p_owner AND mutation_id=p_mutation;
 IF FOUND THEN
  IF r.kind='seed' AND r.chat_id=cid AND r.request_digest=d AND old.revision IS NOT NULL THEN RETURN jsonb_build_object('state','replay','revision',r.result_revision,'currentRevision',old.revision);END IF;
  RETURN jsonb_build_object('state','mutation_conflict');
 END IF;
 actual:=canonical_fixture.preview(p_owner,cid);
 IF actual->>'state'<>'ready' THEN RETURN actual;END IF;
 IF actual IS DISTINCT FROM p_ticket THEN RETURN jsonb_build_object('state','stale');END IF;
 v:=canonical_fixture.source(p_owner,cid);
 IF v->>'state'<>'ready' OR encode(sha256(convert_to(v::text,'UTF8')),'hex') IS DISTINCT FROM actual->>'sourceDigest' THEN RETURN jsonb_build_object('state','stale');END IF;
 INSERT INTO canonical_fixture.records(owner_id,chat_id,revision,envelope,source_digest) VALUES(p_owner,cid,1,v,actual->>'sourceDigest');
 INSERT INTO canonical_fixture.receipts VALUES(p_owner,p_mutation,cid,'seed',d,1);
 RETURN jsonb_build_object('state','created','revision',1);
END $f$;
ALTER FUNCTION canonical_fixture.seed(uuid,jsonb,uuid,boolean) OWNER TO canonical_executor;
REVOKE ALL ON FUNCTION canonical_fixture.seed(uuid,jsonb,uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION canonical_fixture.seed(uuid,jsonb,uuid,boolean) TO envelope_reader;
-- Synthetic user-message append only. Provider/assistant, attachment and research writes are not authorized here.
CREATE FUNCTION canonical_fixture.append_user(p_owner uuid,p_chat uuid,p_expected bigint,p_mutation uuid,p_message uuid,p_text text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE rec canonical_fixture.records%ROWTYPE;r canonical_fixture.receipts%ROWTYPE;d text;next jsonb;stamp timestamptz;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF p_chat IS NULL OR p_expected IS NULL OR p_expected<1 OR p_mutation IS NULL OR p_message IS NULL OR p_text IS NULL OR length(btrim(p_text))=0 OR length(p_text)>100000 THEN RETURN jsonb_build_object('state','invalid');END IF;
 d:=encode(sha256(convert_to(jsonb_build_object('chat',p_chat,'rev',p_expected,'message',p_message,'text',p_text)::text,'UTF8')),'hex');
 PERFORM canonical_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO rec FROM canonical_fixture.records WHERE owner_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF rec.deleted THEN RETURN jsonb_build_object('state','blocked_tombstone');END IF;
 SELECT * INTO r FROM canonical_fixture.receipts WHERE owner_id=p_owner AND mutation_id=p_mutation;
 IF FOUND THEN
  IF r.kind='append' AND r.chat_id=p_chat AND r.request_digest=d THEN RETURN jsonb_build_object('state','replay','revision',r.result_revision,'currentRevision',rec.revision);END IF;
  RETURN jsonb_build_object('state','mutation_conflict');
 END IF;
 IF rec.revision<>p_expected THEN RETURN jsonb_build_object('state','conflict','currentRevision',rec.revision);END IF;
 IF jsonb_array_length(rec.envelope->'messages')>=500 OR EXISTS(SELECT 1 FROM jsonb_array_elements(rec.envelope->'messages') m WHERE m->>'id'=p_message::text) THEN RETURN jsonb_build_object('state','invalid');END IF;
 stamp:=greatest(clock_timestamp(),coalesce((SELECT max((m->>'created_at')::timestamptz) FROM jsonb_array_elements(rec.envelope->'messages') m),'-infinity'::timestamptz)+interval '1 microsecond');
 next:=jsonb_set(rec.envelope,'{messages}',(rec.envelope->'messages')||jsonb_build_array(jsonb_build_object('id',p_message,'chat_id',p_chat,'role','user','content',p_text,'created_at',stamp,'attachments','[]'::jsonb,'citations','[]'::jsonb,'research_job_id',NULL)),false);
 next:=jsonb_set(next,'{chat,updated_at}',to_jsonb(stamp),false);
 IF octet_length(next::text)>1000000 THEN RETURN jsonb_build_object('state','restore_limit');END IF;
 UPDATE canonical_fixture.records SET envelope=next,revision=rec.revision+1 WHERE owner_id=p_owner AND chat_id=p_chat AND revision=p_expected;
 INSERT INTO canonical_fixture.receipts VALUES(p_owner,p_mutation,p_chat,'append',d,rec.revision+1);
 RETURN jsonb_build_object('state','updated','revision',rec.revision+1);
END $f$;
ALTER FUNCTION canonical_fixture.append_user(uuid,uuid,bigint,uuid,uuid,text) OWNER TO canonical_executor;
REVOKE ALL ON FUNCTION canonical_fixture.append_user(uuid,uuid,bigint,uuid,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION canonical_fixture.append_user(uuid,uuid,bigint,uuid,uuid,text) TO envelope_reader;
-- Canonical-only tombstone rehearsal; actual source and Storage deletion is explicitly NOT implemented.
CREATE FUNCTION canonical_fixture.remove_record(p_owner uuid,p_chat uuid,p_expected bigint,p_mutation uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE rec canonical_fixture.records%ROWTYPE;d text;r canonical_fixture.receipts%ROWTYPE;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','confirmation_required');END IF;
 IF p_chat IS NULL OR p_expected IS NULL OR p_expected<1 OR p_mutation IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 d:=encode(sha256(convert_to(jsonb_build_object('chat',p_chat,'rev',p_expected,'delete',true)::text,'UTF8')),'hex');
 PERFORM canonical_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO rec FROM canonical_fixture.records WHERE owner_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO r FROM canonical_fixture.receipts WHERE owner_id=p_owner AND mutation_id=p_mutation;
 IF FOUND THEN
  IF r.kind='delete' AND r.chat_id=p_chat AND r.request_digest=d AND rec.deleted THEN RETURN jsonb_build_object('state','replay','revision',r.result_revision);END IF;
  RETURN jsonb_build_object('state','mutation_conflict');
 END IF;
 IF rec.deleted THEN RETURN jsonb_build_object('state','blocked_tombstone');END IF;
 IF rec.revision<>p_expected THEN RETURN jsonb_build_object('state','conflict','currentRevision',rec.revision);END IF;
 UPDATE canonical_fixture.records SET deleted=true,envelope=NULL,source_digest=NULL,revision=rec.revision+1 WHERE owner_id=p_owner AND chat_id=p_chat AND revision=p_expected;
 DELETE FROM canonical_fixture.receipts WHERE owner_id=p_owner AND chat_id=p_chat;
 INSERT INTO canonical_fixture.receipts VALUES(p_owner,p_mutation,p_chat,'delete',d,rec.revision+1);
 RETURN jsonb_build_object('state','deleted','revision',rec.revision+1);
END $f$;
ALTER FUNCTION canonical_fixture.remove_record(uuid,uuid,bigint,uuid,boolean) OWNER TO canonical_executor;
REVOKE ALL ON FUNCTION canonical_fixture.remove_record(uuid,uuid,bigint,uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION canonical_fixture.remove_record(uuid,uuid,bigint,uuid,boolean) TO envelope_reader;
-- All source content below is synthetic, intentionally same-title and distinct identity.
INSERT INTO envelope_fixture.ai_chats VALUES
('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001','Same title','fixture-model','2026-01-02T00:00:00.123456Z','2026-01-02T00:01:00Z'),
('20000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000001','Empty chat','fixture-model','2026-01-02T00:00:00Z','2026-01-02T00:00:00Z'),
('20000000-0000-4000-8000-000000000005','10000000-0000-4000-8000-000000000001','Stale source','fixture-model','2026-01-02T00:00:00Z','2026-01-02T00:00:00Z'),
('20000000-0000-4000-8000-000000000006','10000000-0000-4000-8000-000000000002','Same title','fixture-model','2026-01-02T00:00:00Z','2026-01-02T00:00:00Z'),
('20000000-0000-4000-8000-000000000007','10000000-0000-4000-8000-000000000001','Race source','fixture-model','2026-01-02T00:00:00Z','2026-01-02T00:00:00Z');
INSERT INTO envelope_fixture.research_jobs VALUES('30000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000003');
INSERT INTO envelope_fixture.research_sources VALUES('40000000-0000-4000-8000-000000000003','30000000-0000-4000-8000-000000000003','https://example.invalid/c','S1');
INSERT INTO envelope_fixture.storage_objects VALUES('chat-attachments','10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000003/60000000-0000-4000-8000-000000000011.png','{"size":16,"mimetype":"image/png"}');
INSERT INTO envelope_fixture.ai_messages VALUES
('60000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000003','user','Synthetic rich question','2026-01-02T00:00:01.123456Z','[{"path":"10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000003/60000000-0000-4000-8000-000000000011.png","name":"fixture.png","mime":"image/png","size":16,"extra":"preserve"}]',NULL,'[]'),
('60000000-0000-4000-8000-000000000012','20000000-0000-4000-8000-000000000003','assistant','Synthetic rich answer','2026-01-02T00:00:01.123456Z','[]','30000000-0000-4000-8000-000000000003','[{"source_id":"40000000-0000-4000-8000-000000000003","url":"https://example.invalid/c","label":"S1","extra":"preserve"}]'),
('60000000-0000-4000-8000-000000000013','20000000-0000-4000-8000-000000000005','user','Before change','2026-01-02T00:00:01Z','[]',NULL,'[]'),
('60000000-0000-4000-8000-000000000014','20000000-0000-4000-8000-000000000006','user','FOREIGN_CANONICAL_SENTINEL','2026-01-02T00:00:01Z','[]',NULL,'[]'),
('60000000-0000-4000-8000-000000000015','20000000-0000-4000-8000-000000000007','user','Race before','2026-01-02T00:00:01Z','[]',NULL,'[]');
SET ROLE envelope_reader;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
DO $t$
DECLARE a uuid:='10000000-0000-4000-8000-000000000001';b uuid:='10000000-0000-4000-8000-000000000002';c uuid:='20000000-0000-4000-8000-000000000003';empty_id uuid:='20000000-0000-4000-8000-000000000004';foreign_id uuid:='20000000-0000-4000-8000-000000000006';t jsonb;v jsonb;
BEGIN
 IF has_table_privilege(current_user,'canonical_fixture.records','INSERT,UPDATE,DELETE') OR has_table_privilege(current_user,'canonical_fixture.receipts','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'direct canonical access beyond own read';END IF;
 IF canonical_fixture.preview(a,foreign_id)->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign source disclosure';END IF;
 BEGIN PERFORM canonical_fixture.preview(b,foreign_id);RAISE EXCEPTION 'foreign expected owner';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF canonical_fixture.preview(a,'20000000-0000-4000-8000-000000000001')->>'state'<>'blocked_tombstone' THEN RAISE EXCEPTION 'old mapped deleted source resurrected';END IF;
 t:=canonical_fixture.preview(a,c);
 IF t->>'state'<>'ready' OR t->>'canonicalId'<>c::text OR t::text LIKE '%Synthetic rich%' THEN RAISE EXCEPTION 'seed ticket not exact';END IF;
 IF canonical_fixture.seed(a,t,'70000000-0000-4000-8000-000000000011',false)->>'state'<>'confirmation_required' THEN RAISE EXCEPTION 'confirmation bypass';END IF;
 IF canonical_fixture.seed(a,t,'70000000-0000-4000-8000-000000000011',true)->>'state'<>'created' THEN RAISE EXCEPTION 'seed failure';END IF;
 SELECT envelope INTO v FROM canonical_fixture.records WHERE owner_id=a AND chat_id=c;
 IF v IS DISTINCT FROM canonical_fixture.source(a,c) OR v->'messages'->0->'attachments'->0->>'extra'<>'preserve' OR v->'messages'->1->'citations'->0->>'extra'<>'preserve' THEN RAISE EXCEPTION 'lossless seed failed';END IF;
 IF canonical_fixture.seed(a,t,'70000000-0000-4000-8000-000000000011',true)->>'state'<>'replay' OR canonical_fixture.seed(a,t,'70000000-0000-4000-8000-000000000012',true)->>'state'<>'already_seeded' THEN RAISE EXCEPTION 'seed idempotence';END IF;
 IF canonical_fixture.append_user(a,c,1,'70000000-0000-4000-8000-000000000013','60000000-0000-4000-8000-000000000016','New synthetic')->>'state'<>'updated' OR canonical_fixture.append_user(a,c,1,'70000000-0000-4000-8000-000000000013','60000000-0000-4000-8000-000000000016','New synthetic')->>'state'<>'replay' OR canonical_fixture.append_user(a,c,1,'70000000-0000-4000-8000-000000000014','60000000-0000-4000-8000-000000000017','Stale synthetic')->>'state'<>'conflict' THEN RAISE EXCEPTION 'write CAS/idempotence';END IF;
 IF (SELECT jsonb_array_length(envelope->'messages') FROM canonical_fixture.records WHERE owner_id=a AND chat_id=c)<>3 OR NOT (SELECT envelope->'messages'->0 IS NOT DISTINCT FROM v->'messages'->0 FROM canonical_fixture.records WHERE owner_id=a AND chat_id=c) THEN RAISE EXCEPTION 'canonical append lost originals';END IF;
 IF canonical_fixture.remove_record(a,c,2,'70000000-0000-4000-8000-000000000015',true)->>'state'<>'deleted' THEN RAISE EXCEPTION 'canonical delete did not complete';END IF;
 IF canonical_fixture.seed(a,t,'70000000-0000-4000-8000-000000000011',true)->>'state'<>'blocked_tombstone' THEN RAISE EXCEPTION 'deleted source replay not refused';END IF;
 IF EXISTS(SELECT 1 FROM canonical_fixture.records WHERE owner_id=a AND chat_id=c AND (envelope IS NOT NULL OR source_digest IS NOT NULL OR NOT deleted)) THEN RAISE EXCEPTION 'tombstone retained content';END IF;
 IF jsonb_array_length(canonical_fixture.source(a,c)->'messages')<>2 THEN RAISE EXCEPTION 'fixture should not modify source records';END IF;
 t:=canonical_fixture.preview(a,empty_id);
 IF canonical_fixture.seed(a,t,'70000000-0000-4000-8000-000000000016',true)->>'state'<>'created' THEN RAISE EXCEPTION 'empty chat seed refused';END IF;
 IF (SELECT jsonb_array_length(envelope->'messages') FROM canonical_fixture.records WHERE owner_id=a AND chat_id=empty_id) IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'empty chat lost';END IF;
 t:=canonical_fixture.preview(a,'20000000-0000-4000-8000-000000000005');PERFORM set_config('canonical_fixture.stale_ticket',t::text,false);
END $t$;
RESET ROLE;
-- Emulate a cooperating legacy source writer. The shared per-entity lock is a required future cutover invariant.
BEGIN;
SELECT canonical_fixture.lock_entity('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000005');
UPDATE envelope_fixture.ai_messages SET content='Changed source' WHERE id='60000000-0000-4000-8000-000000000013';
COMMIT;
SET ROLE envelope_reader;
DO $t$ BEGIN IF canonical_fixture.seed('10000000-0000-4000-8000-000000000001',current_setting('canonical_fixture.stale_ticket')::jsonb,'70000000-0000-4000-8000-000000000017',true)->>'state'<>'stale' THEN RAISE EXCEPTION 'stale source accepted';END IF;END $t$;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
DO $t$ DECLARE b uuid:='10000000-0000-4000-8000-000000000002';c uuid:='20000000-0000-4000-8000-000000000006';v jsonb;BEGIN
 IF EXISTS(SELECT 1 FROM canonical_fixture.records) THEN RAISE EXCEPTION 'foreign canonical rows exposed';END IF;
 v:=canonical_fixture.preview(b,c);
 IF canonical_fixture.seed(b,v,'70000000-0000-4000-8000-000000000011',true)->>'state'<>'created' THEN RAISE EXCEPTION 'second account seed failed';END IF;
 IF (SELECT count(*) FROM canonical_fixture.records)<>1 THEN RAISE EXCEPTION 'second account separation/idempotence scope';END IF;
 IF EXISTS(SELECT 1 FROM canonical_fixture.records WHERE owner_id<>b) THEN RAISE EXCEPTION 'cross-account record';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF (SELECT count(*) FROM canonical_fixture.receipts WHERE chat_id='20000000-0000-4000-8000-000000000003')<>1 OR EXISTS(SELECT 1 FROM canonical_fixture.receipts WHERE chat_id='20000000-0000-4000-8000-000000000003' AND kind<>'delete') THEN RAISE EXCEPTION 'deleted canonical content receipts not minimized';END IF;
 RAISE NOTICE 'CANONICAL_LEGACY_ONLY_SEED_PASS exact envelope, empty, source unchanged, confirmed ticket, replay, CAS, tombstone, two accounts';
END $t$;
