-- Isolated in-place revision adapter rehearsal only. No production DDL or user data.
DO $guard$ BEGIN IF current_database()<>'ravdic_lossless_bridge_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable fixture required';END IF;END $guard$;
CREATE SCHEMA shared_fixture;
REVOKE ALL ON SCHEMA shared_fixture FROM PUBLIC;
CREATE ROLE legacy_client NOLOGIN;
CREATE ROLE shared_executor NOLOGIN;
GRANT envelope_reader TO legacy_client,shared_executor;
GRANT USAGE ON SCHEMA shared_fixture TO legacy_client,shared_executor;
GRANT INSERT,UPDATE,DELETE ON envelope_fixture.ai_chats,envelope_fixture.ai_messages TO legacy_client,shared_executor;
CREATE TABLE shared_fixture.control(owner_id uuid PRIMARY KEY,mode text NOT NULL CHECK(mode IN('legacy','canonical')));
CREATE TABLE shared_fixture.revisions(owner_id uuid NOT NULL,chat_id uuid PRIMARY KEY,revision bigint NOT NULL CHECK(revision>0),deleted boolean NOT NULL DEFAULT false);
CREATE TABLE shared_fixture.receipts(owner_id uuid NOT NULL,mutation_id uuid NOT NULL,chat_id uuid NOT NULL,request_hash text NOT NULL,result_revision bigint NOT NULL,PRIMARY KEY(owner_id,mutation_id));
ALTER TABLE shared_fixture.control ENABLE ROW LEVEL SECURITY;
ALTER TABLE shared_fixture.revisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE shared_fixture.receipts ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_revision_executor ON shared_fixture.revisions FOR ALL TO shared_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
CREATE POLICY own_receipt_executor ON shared_fixture.receipts FOR ALL TO shared_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
GRANT SELECT,UPDATE ON shared_fixture.revisions TO shared_executor;
GRANT SELECT,INSERT ON shared_fixture.receipts TO shared_executor;
REVOKE ALL ON ALL TABLES IN SCHEMA shared_fixture FROM PUBLIC;
-- New synthetic plaintext test chats; existing RLS read fixture remains untouched.
INSERT INTO envelope_fixture.ai_chats VALUES
('20000000-0000-4000-8000-000000000021','10000000-0000-4000-8000-000000000001','Same name','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z'),
('20000000-0000-4000-8000-000000000022','10000000-0000-4000-8000-000000000002','Same name','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z'),
('20000000-0000-4000-8000-000000000023','10000000-0000-4000-8000-000000000001','Empty disposable','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z'),
('20000000-0000-4000-8000-000000000024','10000000-0000-4000-8000-000000000001','Race fixture','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z');
INSERT INTO envelope_fixture.ai_messages VALUES
('60000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021','user','Original A','2026-01-03T00:00:01Z','[]',NULL,'[]'),
('60000000-0000-4000-8000-000000000022','20000000-0000-4000-8000-000000000022','user','Original B','2026-01-03T00:00:01Z','[]',NULL,'[]');
INSERT INTO shared_fixture.revisions(owner_id,chat_id,revision) SELECT user_id,id,1 FROM envelope_fixture.ai_chats;
INSERT INTO shared_fixture.control VALUES('10000000-0000-4000-8000-000000000001','legacy'),('10000000-0000-4000-8000-000000000002','legacy');
-- Private, exact-owner mode lookup grants no write ability. Old write policies do not affect SELECT.
CREATE FUNCTION shared_fixture.mode_allowed(p_owner uuid,p_mode text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT p_owner IS NOT NULL AND p_owner=envelope_fixture.uid() AND EXISTS(SELECT 1 FROM shared_fixture.control WHERE owner_id=p_owner AND mode=p_mode)
$f$;
REVOKE ALL ON FUNCTION shared_fixture.mode_allowed(uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.mode_allowed(uuid,text) TO legacy_client,shared_executor;
CREATE POLICY legacy_chat_write ON envelope_fixture.ai_chats FOR ALL TO legacy_client
 USING(user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(user_id,'legacy'))
 WITH CHECK(user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(user_id,'legacy'));
CREATE POLICY canonical_chat_write ON envelope_fixture.ai_chats FOR ALL TO shared_executor
 USING(user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(user_id,'canonical'))
 WITH CHECK(user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(user_id,'canonical'));
CREATE POLICY legacy_message_write ON envelope_fixture.ai_messages FOR ALL TO legacy_client
 USING(EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id=chat_id AND c.user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(c.user_id,'legacy')))
 WITH CHECK(EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id=chat_id AND c.user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(c.user_id,'legacy')));
CREATE POLICY canonical_message_write ON envelope_fixture.ai_messages FOR ALL TO shared_executor
 USING(EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id=chat_id AND c.user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(c.user_id,'canonical')))
 WITH CHECK(EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id=chat_id AND c.user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(c.user_id,'canonical')));
CREATE FUNCTION shared_fixture.lock_entity(p_owner uuid,p_chat uuid) RETURNS void LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$
 SELECT pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_owner::text||':'||p_chat::text,20261229))
$f$;
REVOKE ALL ON FUNCTION shared_fixture.lock_entity(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.lock_entity(uuid,uuid) TO shared_executor;
-- Trigger entry points are not callable by either client. A failed source statement rolls back
-- the sidecar update. A legacy delete records only a minimal tombstone before source deletion.
CREATE FUNCTION shared_fixture.bump_chat() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE owner_id_v uuid;chat_id_v uuid;rec shared_fixture.revisions%ROWTYPE;
BEGIN
 IF TG_OP='UPDATE' AND (OLD.user_id IS DISTINCT FROM NEW.user_id OR OLD.id IS DISTINCT FROM NEW.id) THEN RAISE EXCEPTION 'immutable source identity';END IF;
 IF TG_OP='DELETE' THEN owner_id_v:=OLD.user_id;chat_id_v:=OLD.id;ELSE owner_id_v:=NEW.user_id;chat_id_v:=NEW.id;END IF;
 PERFORM shared_fixture.lock_entity(owner_id_v,chat_id_v);
 SELECT * INTO rec FROM shared_fixture.revisions WHERE chat_id=chat_id_v FOR UPDATE;
 IF TG_OP='INSERT' THEN
  IF FOUND THEN RAISE EXCEPTION 'existing or tombstoned chat identity';END IF;
  INSERT INTO shared_fixture.revisions(owner_id,chat_id,revision) VALUES(owner_id_v,chat_id_v,1);RETURN NEW;
 END IF;
 IF NOT FOUND OR rec.owner_id IS DISTINCT FROM owner_id_v OR rec.deleted THEN RAISE EXCEPTION 'source revision mismatch';END IF;
 UPDATE shared_fixture.revisions SET revision=rec.revision+1,deleted=(TG_OP='DELETE') WHERE chat_id=chat_id_v;
 IF TG_OP='DELETE' THEN RETURN OLD;ELSE RETURN NEW;END IF;
END $f$;
CREATE FUNCTION shared_fixture.bump_message() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE cid uuid;own uuid;rec shared_fixture.revisions%ROWTYPE;
BEGIN
 IF TG_OP='UPDATE' AND (OLD.id IS DISTINCT FROM NEW.id OR OLD.chat_id IS DISTINCT FROM NEW.chat_id) THEN RAISE EXCEPTION 'immutable message identity';END IF;
 cid:=CASE WHEN TG_OP='DELETE' THEN OLD.chat_id ELSE NEW.chat_id END;
 SELECT owner_id INTO own FROM shared_fixture.revisions WHERE chat_id=cid;
 IF NOT FOUND THEN RAISE EXCEPTION 'missing source revision';END IF;
 PERFORM shared_fixture.lock_entity(own,cid);
 SELECT * INTO rec FROM shared_fixture.revisions WHERE chat_id=cid FOR UPDATE;
 IF rec.deleted THEN IF TG_OP='DELETE' THEN RETURN OLD;END IF;RAISE EXCEPTION 'chat tombstoned';END IF;
 UPDATE shared_fixture.revisions SET revision=rec.revision+1 WHERE chat_id=cid;
 IF TG_OP='DELETE' THEN RETURN OLD;ELSE RETURN NEW;END IF;
END $f$;
REVOKE ALL ON FUNCTION shared_fixture.bump_chat(),shared_fixture.bump_message() FROM PUBLIC;
CREATE TRIGGER shared_chat_revision BEFORE INSERT OR UPDATE OR DELETE ON envelope_fixture.ai_chats FOR EACH ROW EXECUTE FUNCTION shared_fixture.bump_chat();
CREATE TRIGGER shared_message_revision BEFORE INSERT OR UPDATE OR DELETE ON envelope_fixture.ai_messages FOR EACH ROW EXECUTE FUNCTION shared_fixture.bump_message();
-- The only new write fixture uses exact CAS and fixed operations (rename/user append).
-- No assistant/provider, attachment, research, import or actual deletion is implemented by this RPC.
CREATE FUNCTION shared_fixture.mutate(p_owner uuid,p_chat uuid,p_expected bigint,p_mutation uuid,p_kind text,p_value text,p_message uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE rec shared_fixture.revisions%ROWTYPE;rr shared_fixture.receipts%ROWTYPE;d text;stamp timestamptz;result_rev bigint;affected integer;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 IF p_chat IS NULL OR p_mutation IS NULL OR p_expected IS NULL OR p_expected<1 OR p_value IS NULL OR length(btrim(p_value))=0 OR p_kind IS NULL OR p_kind NOT IN('rename','append_user') OR (p_kind='rename' AND (length(p_value)>200 OR p_message IS NOT NULL)) OR (p_kind='append_user' AND (length(p_value)>100000 OR p_message IS NULL)) THEN RETURN jsonb_build_object('state','invalid');END IF;
 d:=encode(sha256(convert_to(jsonb_build_object('chat',p_chat,'revision',p_expected,'kind',p_kind,'value',p_value,'msg',p_message)::text,'UTF8')),'hex');
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO rec FROM shared_fixture.revisions WHERE chat_id=p_chat AND owner_id=p_owner FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF rec.deleted THEN RETURN jsonb_build_object('state','blocked_tombstone');END IF;
 SELECT * INTO rr FROM shared_fixture.receipts WHERE owner_id=p_owner AND mutation_id=p_mutation;
 IF FOUND THEN IF rr.chat_id=p_chat AND rr.request_hash=d THEN RETURN jsonb_build_object('state','replay','revision',rr.result_revision,'currentRevision',rec.revision);END IF;RETURN jsonb_build_object('state','mutation_conflict');END IF;
 IF rec.revision<>p_expected THEN RETURN jsonb_build_object('state','conflict','currentRevision',rec.revision);END IF;
 IF p_kind='rename' THEN
  UPDATE envelope_fixture.ai_chats SET title=p_value,updated_at=clock_timestamp() WHERE id=p_chat AND user_id=p_owner;
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'canonical source unavailable';END IF;
 ELSE
  IF (SELECT count(*) FROM envelope_fixture.ai_messages WHERE chat_id=p_chat)>=500 THEN RETURN jsonb_build_object('state','restore_limit');END IF;
  stamp:=greatest(clock_timestamp(),coalesce((SELECT max(created_at) FROM envelope_fixture.ai_messages WHERE chat_id=p_chat),'-infinity'::timestamptz)+interval '1 microsecond');
  BEGIN
   INSERT INTO envelope_fixture.ai_messages(id,chat_id,role,content,created_at,attachments,research_job_id,citations) VALUES(p_message,p_chat,'user',p_value,stamp,'[]',NULL,'[]');
  EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('state','message_conflict');END;
 END IF;
 SELECT revision INTO result_rev FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat;
 IF result_rev IS DISTINCT FROM rec.revision+1 THEN RAISE EXCEPTION 'revision invariant';END IF;
 INSERT INTO shared_fixture.receipts VALUES(p_owner,p_mutation,p_chat,d,result_rev);
 RETURN jsonb_build_object('state','updated','revision',result_rev);
END $f$;
ALTER FUNCTION shared_fixture.mutate(uuid,uuid,bigint,uuid,text,text,uuid) OWNER TO shared_executor;
REVOKE ALL ON FUNCTION shared_fixture.mutate(uuid,uuid,bigint,uuid,text,text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.mutate(uuid,uuid,bigint,uuid,text,text,uuid) TO legacy_client;
-- Scope checks; direct legacy operations work before cutover, update only existing source.
SET ROLE legacy_client;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000021';d uuid:='20000000-0000-4000-8000-000000000023';n integer;BEGIN
 IF has_table_privilege(current_user,'shared_fixture.revisions','INSERT,UPDATE,DELETE') OR has_table_privilege(current_user,'shared_fixture.receipts','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'direct sidecar permission';END IF;
 IF shared_fixture.mutate(a,c,1,'70000000-0000-4000-8000-000000000021','rename','blocked',NULL)->>'state'<>'not_enabled' THEN RAISE EXCEPTION 'default legacy gate';END IF;
 UPDATE envelope_fixture.ai_chats SET title='Legacy rename' WHERE id=c;GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'legacy operation changed';END IF;
 DELETE FROM envelope_fixture.ai_chats WHERE id=d;GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'legacy delete failed';END IF;
 BEGIN INSERT INTO envelope_fixture.ai_chats VALUES(d,a,'Stale resurrection','fixture',clock_timestamp(),clock_timestamp());RAISE EXCEPTION 'tombstone ignored';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'existing or tombstoned chat identity' THEN RAISE;END IF;END;
END $t$;
RESET ROLE;
DO $t$ BEGIN IF (SELECT revision FROM shared_fixture.revisions WHERE chat_id='20000000-0000-4000-8000-000000000021')<>2 OR NOT (SELECT deleted FROM shared_fixture.revisions WHERE chat_id='20000000-0000-4000-8000-000000000023') THEN RAISE EXCEPTION 'legacy revision/tombstone not recorded';END IF;END $t$;
-- Isolated opt-in; production must not switch old clients until replacement routes are verified.
UPDATE shared_fixture.control SET mode='canonical' WHERE owner_id='10000000-0000-4000-8000-000000000001';
SET ROLE legacy_client;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';b uuid:='10000000-0000-4000-8000-000000000002';c uuid:='20000000-0000-4000-8000-000000000021';n integer;v jsonb;BEGIN
 UPDATE envelope_fixture.ai_chats SET title='Old client stale' WHERE id=c;GET DIAGNOSTICS n=ROW_COUNT;IF n<>0 THEN RAISE EXCEPTION 'obsolete direct writer allowed';END IF;
 BEGIN INSERT INTO envelope_fixture.ai_messages(id,chat_id,role,content,created_at) VALUES('60000000-0000-4000-8000-000000000025',c,'user','Bypass',clock_timestamp());RAISE EXCEPTION 'obsolete direct append allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF (SELECT title FROM envelope_fixture.ai_chats WHERE id=c) IS DISTINCT FROM 'Legacy rename' THEN RAISE EXCEPTION 'legacy read disrupted';END IF;
 v:=shared_fixture.mutate(a,c,2,'70000000-0000-4000-8000-000000000022','rename','Canonical rename',NULL);
 IF v->>'state'<>'updated' OR v->>'revision'<>'3' THEN RAISE EXCEPTION 'canonical rename failed %',v;END IF;
 IF shared_fixture.mutate(a,c,2,'70000000-0000-4000-8000-000000000022','rename','Canonical rename',NULL)->>'state'<>'replay' THEN RAISE EXCEPTION 'rename replay';END IF;
 IF shared_fixture.mutate(a,c,2,'70000000-0000-4000-8000-000000000023','rename','Stale rename',NULL)->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale rename allowed';END IF;
 IF shared_fixture.mutate(a,c,3,'70000000-0000-4000-8000-000000000024','append_user','Canonical append','60000000-0000-4000-8000-000000000026')->>'state'<>'updated' THEN RAISE EXCEPTION 'append failed';END IF;
 IF (SELECT count(*) FROM envelope_fixture.ai_messages WHERE chat_id=c)<>2 OR (SELECT content FROM envelope_fixture.ai_messages WHERE id='60000000-0000-4000-8000-000000000021') IS DISTINCT FROM 'Original A' THEN RAISE EXCEPTION 'source messages changed or duplicated';END IF;
 IF shared_fixture.mutate(a,'20000000-0000-4000-8000-000000000022',1,'70000000-0000-4000-8000-000000000025','rename','Foreign',NULL)->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign mutation';END IF;
END $t$;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
DO $t$ DECLARE n integer;BEGIN
 IF EXISTS(SELECT 1 FROM envelope_fixture.ai_chats WHERE id='20000000-0000-4000-8000-000000000021') THEN RAISE EXCEPTION 'foreign read';END IF;
 UPDATE envelope_fixture.ai_chats SET title='B still legacy' WHERE id='20000000-0000-4000-8000-000000000022';GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'nonpilot old client disrupted';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF (SELECT revision FROM shared_fixture.revisions WHERE chat_id='20000000-0000-4000-8000-000000000021')<>4 OR (SELECT revision FROM shared_fixture.revisions WHERE chat_id='20000000-0000-4000-8000-000000000022')<>2 OR (SELECT count(*) FROM envelope_fixture.ai_chats WHERE id='20000000-0000-4000-8000-000000000021')<>1 THEN RAISE EXCEPTION 'revision/physical single source invariant';END IF;
 RAISE NOTICE 'SHARED_INPLACE_REVISION_PASS single source, no duplicate payload, default legacy, owner-scoped gate, old direct write refusal, revision CAS/replay, tombstone, second account unaffected';
END $t$;
