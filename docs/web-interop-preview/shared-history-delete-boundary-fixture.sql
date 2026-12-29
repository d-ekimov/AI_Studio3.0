-- Synthetic local PostgreSQL only. storage_objects is a fixture stand-in, not Storage API deletion.
DO $guard$ BEGIN IF current_database()<>'ravdic_lossless_bridge_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable fixture required';END IF;END $guard$;
CREATE ROLE shared_delete_executor NOLOGIN;
CREATE ROLE fixture_storage_worker NOLOGIN;
GRANT envelope_reader TO shared_delete_executor;
GRANT USAGE ON SCHEMA shared_fixture TO shared_delete_executor,fixture_storage_worker;
GRANT SELECT,UPDATE ON shared_fixture.revisions TO shared_delete_executor;
GRANT SELECT,DELETE ON shared_fixture.receipts TO shared_delete_executor;
GRANT SELECT,UPDATE ON shared_fixture.turns TO shared_delete_executor;
CREATE POLICY own_delete_turn ON shared_fixture.turns FOR ALL TO shared_delete_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
GRANT EXECUTE ON FUNCTION shared_fixture.lock_entity(uuid,uuid),shared_fixture.mode_allowed(uuid,text) TO shared_delete_executor;
GRANT DELETE ON envelope_fixture.ai_chats,envelope_fixture.ai_messages,envelope_fixture.storage_objects TO shared_delete_executor;
GRANT DELETE ON envelope_fixture.storage_objects TO legacy_client;
CREATE POLICY own_delete_revision ON shared_fixture.revisions FOR ALL TO shared_delete_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
CREATE POLICY own_delete_receipts ON shared_fixture.receipts FOR ALL TO shared_delete_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
CREATE POLICY canonical_chat_delete ON envelope_fixture.ai_chats FOR DELETE TO shared_delete_executor USING(user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(user_id,'canonical'));
CREATE POLICY canonical_message_delete ON envelope_fixture.ai_messages FOR DELETE TO shared_delete_executor USING(EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id=chat_id AND c.user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(c.user_id,'canonical')));
-- Critical separate boundary: an old web client removes Storage objects before deleting its chat.
-- Mode gate must apply to the object's delete operation too, not only SQL rows.
CREATE POLICY legacy_storage_delete ON envelope_fixture.storage_objects FOR DELETE TO legacy_client USING(bucket_id='chat-attachments' AND split_part(name,'/',1)=(SELECT envelope_fixture.uid())::text AND split_part(name,'/',2)='chat' AND EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id::text=split_part(name,'/',3) AND c.user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(c.user_id,'legacy')));
CREATE POLICY canonical_storage_worker_delete ON envelope_fixture.storage_objects FOR DELETE TO shared_delete_executor USING(bucket_id='chat-attachments' AND split_part(name,'/',1)=(SELECT envelope_fixture.uid())::text AND split_part(name,'/',2)='chat' AND EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id::text=split_part(name,'/',3) AND c.user_id=(SELECT envelope_fixture.uid()) AND shared_fixture.mode_allowed(c.user_id,'canonical')));
CREATE TABLE shared_fixture.deletion_intents(owner_id uuid NOT NULL,chat_id uuid NOT NULL,mutation_id uuid NOT NULL,expected_revision bigint NOT NULL,mode text NOT NULL CHECK(mode IN('deleting','done')),planned_count integer NOT NULL CHECK(planned_count>=0),PRIMARY KEY(owner_id,chat_id),UNIQUE(owner_id,mutation_id));
CREATE TABLE shared_fixture.deletion_files(owner_id uuid NOT NULL,chat_id uuid NOT NULL,object_name text NOT NULL,metadata jsonb NOT NULL,removed boolean NOT NULL DEFAULT false,PRIMARY KEY(owner_id,chat_id,object_name));
ALTER TABLE shared_fixture.deletion_intents ENABLE ROW LEVEL SECURITY;
ALTER TABLE shared_fixture.deletion_files ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_intent ON shared_fixture.deletion_intents FOR ALL TO shared_delete_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
CREATE POLICY own_files ON shared_fixture.deletion_files FOR ALL TO shared_delete_executor USING(owner_id=(SELECT envelope_fixture.uid())) WITH CHECK(owner_id=(SELECT envelope_fixture.uid()));
GRANT SELECT,INSERT,UPDATE ON shared_fixture.deletion_intents TO shared_delete_executor;
GRANT SELECT,INSERT,UPDATE,DELETE ON shared_fixture.deletion_files TO shared_delete_executor;
REVOKE ALL ON shared_fixture.deletion_intents,shared_fixture.deletion_files FROM PUBLIC;
CREATE FUNCTION shared_fixture.is_deleting(p_chat uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM shared_fixture.deletion_intents WHERE owner_id=envelope_fixture.uid() AND chat_id=p_chat AND mode='deleting')
$f$;
REVOKE ALL ON FUNCTION shared_fixture.is_deleting(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.is_deleting(uuid) TO legacy_client,shared_executor,shared_delete_executor;
-- Trigger remains invoker to distinguish distinct fixture executor roles. The direct caller
-- cannot acquire shared_delete_executor (NOLOGIN, no role membership).
CREATE FUNCTION shared_fixture.deletion_guard() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE cid uuid;
BEGIN
 IF TG_TABLE_NAME='ai_chats' THEN cid:=CASE WHEN TG_OP='DELETE' THEN OLD.id ELSE NEW.id END;
 ELSE cid:=CASE WHEN TG_OP='DELETE' THEN OLD.chat_id ELSE NEW.chat_id END;END IF;
 IF shared_fixture.is_deleting(cid) AND NOT (current_user='shared_delete_executor' AND TG_OP='DELETE') THEN RAISE EXCEPTION 'deletion pending' USING ERRCODE='42501';END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;ELSE RETURN NEW;END IF;
END $f$;
REVOKE ALL ON FUNCTION shared_fixture.deletion_guard() FROM PUBLIC;
CREATE TRIGGER a_shared_deletion_guard BEFORE INSERT OR UPDATE OR DELETE ON envelope_fixture.ai_chats FOR EACH ROW EXECUTE FUNCTION shared_fixture.deletion_guard();
CREATE TRIGGER a_shared_deletion_guard BEFORE INSERT OR UPDATE OR DELETE ON envelope_fixture.ai_messages FOR EACH ROW EXECUTE FUNCTION shared_fixture.deletion_guard();
CREATE FUNCTION shared_fixture.prepare_delete(p_owner uuid,p_chat uuid,p_revision bigint,p_mutation uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE rev shared_fixture.revisions%ROWTYPE;d shared_fixture.deletion_intents%ROWTYPE;prefix text;n integer;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','confirmation_required');END IF;
 IF p_chat IS NULL OR p_mutation IS NULL OR p_revision IS NULL OR p_revision<1 THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO d FROM shared_fixture.deletion_intents WHERE owner_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF FOUND THEN IF d.mutation_id=p_mutation AND d.expected_revision=p_revision THEN RETURN jsonb_build_object('state',d.mode,'objects',d.planned_count);END IF;RETURN jsonb_build_object('state','deletion_conflict');END IF;
 IF EXISTS(SELECT 1 FROM shared_fixture.deletion_intents WHERE owner_id=p_owner AND mutation_id=p_mutation) THEN RETURN jsonb_build_object('state','mutation_conflict');END IF;
 IF EXISTS(SELECT 1 FROM shared_fixture.turns WHERE owner_id=p_owner AND chat_id=p_chat AND state IN('prepared','dispatched','unknown','needs_reconcile')) THEN RETURN jsonb_build_object('state','turn_pending');END IF;
 SELECT * INTO rev FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF rev.deleted THEN RETURN jsonb_build_object('state','blocked_tombstone');END IF;
 IF rev.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 prefix:=p_owner::text||'/chat/'||p_chat::text||'/';
 IF EXISTS(SELECT 1 FROM envelope_fixture.storage_objects o WHERE o.bucket_id='chat-attachments' AND strpos(o.name,prefix)=1 AND (array_length(string_to_array(o.name,'/'),1)<>4 OR split_part(o.name,'/',4) IN('','.','..') OR coalesce(o.metadata->>'size','') !~ '^[0-9]{1,8}$' OR coalesce(o.metadata->>'mimetype','')='')) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 INSERT INTO shared_fixture.deletion_files(owner_id,chat_id,object_name,metadata) SELECT p_owner,p_chat,o.name,o.metadata FROM envelope_fixture.storage_objects o WHERE o.bucket_id='chat-attachments' AND strpos(o.name,prefix)=1;
 GET DIAGNOSTICS n=ROW_COUNT;
 INSERT INTO shared_fixture.deletion_intents VALUES(p_owner,p_chat,p_mutation,p_revision,'deleting',n);
 RETURN jsonb_build_object('state','deleting','objects',n);
END $f$;
ALTER FUNCTION shared_fixture.prepare_delete(uuid,uuid,bigint,uuid,boolean) OWNER TO shared_delete_executor;
REVOKE ALL ON FUNCTION shared_fixture.prepare_delete(uuid,uuid,bigint,uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.prepare_delete(uuid,uuid,bigint,uuid,boolean) TO legacy_client;
-- The fixture worker simulates exact Storage API removal / absence reconciliation.
-- A production worker must call the real Storage API; never delete storage.objects directly.
CREATE FUNCTION shared_fixture.worker_remove(p_owner uuid,p_chat uuid,p_mutation uuid,p_name text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE d shared_fixture.deletion_intents%ROWTYPE;f shared_fixture.deletion_files%ROWTYPE;actual jsonb;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO d FROM shared_fixture.deletion_intents WHERE owner_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR d.mode<>'deleting' OR d.mutation_id IS DISTINCT FROM p_mutation THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO f FROM shared_fixture.deletion_files WHERE owner_id=p_owner AND chat_id=p_chat AND object_name=p_name FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','path_denied');END IF;
 SELECT metadata INTO actual FROM envelope_fixture.storage_objects WHERE bucket_id='chat-attachments' AND name=p_name;
 IF NOT FOUND THEN
  UPDATE shared_fixture.deletion_files SET removed=true WHERE owner_id=p_owner AND chat_id=p_chat AND object_name=p_name;
  RETURN jsonb_build_object('state','already_absent');
 END IF;
 IF f.removed OR actual IS DISTINCT FROM f.metadata THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 DELETE FROM envelope_fixture.storage_objects WHERE bucket_id='chat-attachments' AND name=p_name AND metadata=f.metadata;
 IF FOUND THEN UPDATE shared_fixture.deletion_files SET removed=true WHERE owner_id=p_owner AND chat_id=p_chat AND object_name=p_name;RETURN jsonb_build_object('state','removed');END IF;
 RETURN jsonb_build_object('state','uncertain');
END $f$;
ALTER FUNCTION shared_fixture.worker_remove(uuid,uuid,uuid,text) OWNER TO shared_delete_executor;
REVOKE ALL ON FUNCTION shared_fixture.worker_remove(uuid,uuid,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.worker_remove(uuid,uuid,uuid,text) TO fixture_storage_worker;
CREATE FUNCTION shared_fixture.finish_delete(p_owner uuid,p_chat uuid,p_mutation uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE d shared_fixture.deletion_intents%ROWTYPE;rev shared_fixture.revisions%ROWTYPE;prefix text;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_owner THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501';END IF;
 IF NOT shared_fixture.mode_allowed(p_owner,'canonical') THEN RETURN jsonb_build_object('state','not_enabled');END IF;
 PERFORM shared_fixture.lock_entity(p_owner,p_chat);
 SELECT * INTO d FROM shared_fixture.deletion_intents WHERE owner_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR d.mutation_id IS DISTINCT FROM p_mutation THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF d.mode='done' THEN RETURN jsonb_build_object('state','replay');END IF;
 IF EXISTS(SELECT 1 FROM shared_fixture.turns WHERE owner_id=p_owner AND chat_id=p_chat AND state IN('prepared','dispatched','unknown','needs_reconcile')) THEN RETURN jsonb_build_object('state','turn_pending');END IF;
 SELECT * INTO rev FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR rev.deleted OR rev.revision<>d.expected_revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF EXISTS(SELECT 1 FROM shared_fixture.deletion_files WHERE owner_id=p_owner AND chat_id=p_chat AND NOT removed) THEN RETURN jsonb_build_object('state','waiting_files');END IF;
 prefix:=p_owner::text||'/chat/'||p_chat::text||'/';
 IF EXISTS(SELECT 1 FROM envelope_fixture.storage_objects WHERE bucket_id='chat-attachments' AND strpos(name,prefix)=1) THEN RETURN jsonb_build_object('state','waiting_files');END IF;
 DELETE FROM envelope_fixture.ai_messages WHERE chat_id=p_chat;
 DELETE FROM envelope_fixture.ai_chats WHERE id=p_chat AND user_id=p_owner;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM shared_fixture.revisions WHERE owner_id=p_owner AND chat_id=p_chat AND deleted) THEN RAISE EXCEPTION 'source tombstone missing';END IF;
 DELETE FROM shared_fixture.receipts WHERE owner_id=p_owner AND chat_id=p_chat;
 UPDATE shared_fixture.turns SET pending_text=NULL WHERE owner_id=p_owner AND chat_id=p_chat;
 DELETE FROM shared_fixture.deletion_files WHERE owner_id=p_owner AND chat_id=p_chat;
 UPDATE shared_fixture.deletion_intents SET mode='done' WHERE owner_id=p_owner AND chat_id=p_chat;
 RETURN jsonb_build_object('state','deleted','objects',d.planned_count);
END $f$;
ALTER FUNCTION shared_fixture.finish_delete(uuid,uuid,uuid) OWNER TO shared_delete_executor;
REVOKE ALL ON FUNCTION shared_fixture.finish_delete(uuid,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION shared_fixture.finish_delete(uuid,uuid,uuid) TO legacy_client;
-- Fixture-only dedicated source with two objects, and a distinct second-account object.
INSERT INTO envelope_fixture.ai_chats VALUES('20000000-0000-4000-8000-000000000025','10000000-0000-4000-8000-000000000001','Delete fixture','fixture','2026-01-03T00:00:00Z','2026-01-03T00:00:00Z');
INSERT INTO envelope_fixture.ai_messages VALUES('60000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000025','user','Synthetic deletion text','2026-01-03T00:00:01Z','[]',NULL,'[]');
INSERT INTO envelope_fixture.storage_objects VALUES
('chat-attachments','10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000025/a.png','{"size":16,"mimetype":"image/png"}'),
('chat-attachments','10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000025/b.png','{"size":20,"mimetype":"image/png"}'),
('chat-attachments','10000000-0000-4000-8000-000000000002/chat/20000000-0000-4000-8000-000000000022/foreign.png','{"size":18,"mimetype":"image/png"}');
SET ROLE legacy_client;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000025';m uuid:='70000000-0000-4000-8000-000000000041';n integer;v jsonb;BEGIN
 IF has_function_privilege(current_user,'shared_fixture.worker_remove(uuid,uuid,uuid,text)','EXECUTE') OR has_table_privilege(current_user,'shared_fixture.deletion_files','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'worker or ticket privileges leaked';END IF;
 DELETE FROM envelope_fixture.storage_objects WHERE name=a::text||'/chat/'||c::text||'/a.png';GET DIAGNOSTICS n=ROW_COUNT;IF n<>0 THEN RAISE EXCEPTION 'obsolete direct storage deletion allowed';END IF;
 IF shared_fixture.prepare_delete(a,c,2,m,false)->>'state'<>'confirmation_required' OR shared_fixture.prepare_delete(a,c,1,m,true)->>'state'<>'conflict' THEN RAISE EXCEPTION 'confirmation or revision bypass';END IF;
 v:=shared_fixture.prepare_delete(a,c,2,m,true);
 IF v->>'state'<>'deleting' OR v->>'objects'<>'2' THEN RAISE EXCEPTION 'deletion plan failed %',v;END IF;
 BEGIN PERFORM shared_fixture.mutate(a,c,2,'70000000-0000-4000-8000-000000000042','append_user','Must refuse','60000000-0000-4000-8000-000000000042');RAISE EXCEPTION 'write during deletion';EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'deletion pending' THEN RAISE;END IF;END;
 IF shared_fixture.finish_delete(a,c,m)->>'state'<>'waiting_files' THEN RAISE EXCEPTION 'premature finalize';END IF;
END $t$;
RESET ROLE;
SET ROLE fixture_storage_worker;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000025';m uuid:='70000000-0000-4000-8000-000000000041';BEGIN
 IF shared_fixture.worker_remove(a,c,m,'10000000-0000-4000-8000-000000000002/chat/20000000-0000-4000-8000-000000000022/foreign.png')->>'state'<>'path_denied' THEN RAISE EXCEPTION 'foreign object worker bypass';END IF;
 IF shared_fixture.worker_remove(a,c,m,a::text||'/chat/'||c::text||'/a.png')->>'state'<>'removed' THEN RAISE EXCEPTION 'known object removal failed';END IF;
END $t$;
RESET ROLE;
SET ROLE legacy_client;
DO $t$ BEGIN IF shared_fixture.finish_delete('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000025','70000000-0000-4000-8000-000000000041')->>'state'<>'waiting_files' THEN RAISE EXCEPTION 'partial removal incorrectly finalized';END IF;END $t$;
RESET ROLE;
-- Synthetic lost transport acknowledgement: object absent but deletion_files receipt still pending.
DELETE FROM envelope_fixture.storage_objects WHERE name='10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000025/b.png';
SET ROLE fixture_storage_worker;
DO $t$ BEGIN IF shared_fixture.worker_remove('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000025','70000000-0000-4000-8000-000000000041','10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000025/b.png')->>'state'<>'already_absent' THEN RAISE EXCEPTION 'lost receipt not safely reconciled';END IF;END $t$;
RESET ROLE;
SET ROLE legacy_client;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000025';m uuid:='70000000-0000-4000-8000-000000000041';BEGIN
 IF shared_fixture.finish_delete(a,c,m)->>'state'<>'deleted' THEN RAISE EXCEPTION 'confirmed deletion failed';END IF;
 IF shared_fixture.finish_delete(a,c,m)->>'state'<>'replay' THEN RAISE EXCEPTION 'delete retry not idempotent';END IF;
 IF shared_fixture.mutate(a,c,2,'70000000-0000-4000-8000-000000000043','rename','Resurrect',NULL)->>'state'<>'blocked_tombstone' THEN RAISE EXCEPTION 'replay resurrected deleted data';END IF;
END $t$;
RESET ROLE;
DO $t$ DECLARE c uuid:='20000000-0000-4000-8000-000000000025';BEGIN
 IF EXISTS(SELECT 1 FROM envelope_fixture.ai_chats WHERE id=c) OR EXISTS(SELECT 1 FROM envelope_fixture.ai_messages WHERE chat_id=c) OR EXISTS(SELECT 1 FROM shared_fixture.deletion_files WHERE chat_id=c) OR EXISTS(SELECT 1 FROM envelope_fixture.storage_objects WHERE name LIKE '%/20000000-0000-4000-8000-000000000025/%') OR NOT EXISTS(SELECT 1 FROM shared_fixture.revisions WHERE chat_id=c AND deleted) OR NOT EXISTS(SELECT 1 FROM envelope_fixture.storage_objects WHERE name='10000000-0000-4000-8000-000000000002/chat/20000000-0000-4000-8000-000000000022/foreign.png') THEN RAISE EXCEPTION 'deletion scope/tombstone/cleanup failed';END IF;
 RAISE NOTICE 'SHARED_STORAGE_DELETE_BOUNDARY_PASS old client blocked before object deletion, confirmed exact ticket, partial/unknown reconciliation, final source/tombstone, foreign intact';
END $t$;
