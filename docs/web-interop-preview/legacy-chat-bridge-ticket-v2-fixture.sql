-- Runs after synthetic envelope fixture; private read-only migration ticket rehearsal.
DO $guard$ BEGIN IF current_database()<>'ravdic_lossless_bridge_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable fixture required'; END IF; END $guard$;
CREATE TABLE envelope_fixture.ai_mobile_chat_records(user_id uuid NOT NULL,id text NOT NULL,revision bigint NOT NULL CHECK(revision>0),deleted boolean NOT NULL,deleting boolean NOT NULL,payload jsonb,PRIMARY KEY(user_id,id));
CREATE TABLE envelope_fixture.ai_sync_import_map(user_id uuid NOT NULL,source_namespace uuid NOT NULL,entity_kind text NOT NULL,local_id text NOT NULL,target_id uuid NOT NULL,PRIMARY KEY(user_id,source_namespace,entity_kind,local_id));
ALTER TABLE envelope_fixture.ai_mobile_chat_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE envelope_fixture.ai_sync_import_map ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_mobile ON envelope_fixture.ai_mobile_chat_records FOR SELECT TO envelope_reader USING(user_id=(SELECT envelope_fixture.uid()));
CREATE POLICY own_map ON envelope_fixture.ai_sync_import_map FOR SELECT TO envelope_reader USING(user_id=(SELECT envelope_fixture.uid()));
GRANT SELECT ON envelope_fixture.ai_mobile_chat_records,envelope_fixture.ai_sync_import_map TO envelope_reader;
-- Reset synthetic envelope after earlier corruption tests; never run on a real repository.
UPDATE envelope_fixture.ai_messages SET content='Synthetic question',attachments='[{"path":"10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000001/50000000-0000-4000-8000-000000000001.png","name":"sample.png","mime":"image/png","size":16}]' WHERE id='60000000-0000-4000-8000-000000000001';
UPDATE envelope_fixture.ai_messages SET research_job_id='30000000-0000-4000-8000-000000000001' WHERE id='60000000-0000-4000-8000-000000000002';
CREATE FUNCTION envelope_fixture.plan_ticket(p_expected uuid,p_legacy uuid,p_mobile text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
DECLARE u uuid:=envelope_fixture.uid(); m envelope_fixture.ai_mobile_chat_records%ROWTYPE; e jsonb; linked bigint; inverse bigint; ms jsonb; rs jsonb; rich boolean; decision text;
BEGIN
 IF u IS NULL OR u IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501'; END IF;
 IF p_mobile IS NULL OR p_mobile !~ '^[A-Za-z0-9._:-]{1,128}$' THEN RETURN jsonb_build_object('state','invalid'); END IF;
 IF NOT EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id=p_legacy AND c.user_id=u) THEN RETURN jsonb_build_object('state','not_found'); END IF;
 SELECT * INTO m FROM envelope_fixture.ai_mobile_chat_records WHERE user_id=u AND id=p_mobile;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found'); END IF;
 -- Links by exact stable UUID/cloud-id or explicit own receipt, never names/contents.
 SELECT count(DISTINCT a.id) INTO linked FROM envelope_fixture.ai_mobile_chat_records a WHERE a.user_id=u AND (a.id=p_legacy::text OR a.id='cloud-'||p_legacy::text OR EXISTS(SELECT 1 FROM envelope_fixture.ai_sync_import_map x WHERE x.user_id=u AND x.entity_kind='chat' AND x.local_id=a.id AND x.target_id=p_legacy));
 SELECT count(DISTINCT c.id) INTO inverse FROM envelope_fixture.ai_chats c WHERE c.user_id=u AND (p_mobile=c.id::text OR p_mobile='cloud-'||c.id::text OR EXISTS(SELECT 1 FROM envelope_fixture.ai_sync_import_map x WHERE x.user_id=u AND x.entity_kind='chat' AND x.local_id=p_mobile AND x.target_id=c.id));
 IF linked>1 OR inverse>1 THEN RETURN jsonb_build_object('state','ambiguous'); END IF;
 IF linked<>1 OR inverse<>1 OR NOT(p_mobile=p_legacy::text OR p_mobile='cloud-'||p_legacy::text OR EXISTS(SELECT 1 FROM envelope_fixture.ai_sync_import_map x WHERE x.user_id=u AND x.entity_kind='chat' AND x.local_id=p_mobile AND x.target_id=p_legacy)) THEN RETURN jsonb_build_object('state','unmapped'); END IF;
 IF m.deleted OR m.deleting THEN RETURN jsonb_build_object('state','blocked_tombstone'); END IF;
 IF jsonb_typeof(m.payload) IS DISTINCT FROM 'object' OR octet_length(m.payload::text)>1000000 OR jsonb_typeof(m.payload->'messages') IS DISTINCT FROM 'array' OR jsonb_typeof(m.payload->'roles') IS DISTINCT FROM 'array' OR jsonb_typeof(m.payload->'title') IS DISTINCT FROM 'string' OR jsonb_typeof(m.payload->'model_id') IS DISTINCT FROM 'string' OR jsonb_typeof(m.payload->'attachments') IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('state','unsupported_mobile'); END IF;
 e:=envelope_fixture.read_v2(u,p_legacy);IF e->>'state'<>'ready' THEN RETURN jsonb_build_object('state','blocked_legacy','reason',e->>'state'); END IF;
 SELECT jsonb_agg(x.value->'content' ORDER BY x.ord),jsonb_agg(x.value->'role' ORDER BY x.ord),coalesce(bool_or(jsonb_array_length(x.value->'attachments')>0 OR jsonb_array_length(x.value->'citations')>0 OR x.value->>'research_job_id' IS NOT NULL),false) INTO ms,rs,rich FROM jsonb_array_elements(e->'messages') WITH ORDINALITY x(value,ord);
 IF m.payload->'messages' IS DISTINCT FROM ms OR m.payload->'roles' IS DISTINCT FROM rs OR m.payload->>'title' IS DISTINCT FROM e->'chat'->>'title' OR m.payload->>'model_id' IS DISTINCT FROM e->'chat'->>'model' THEN decision:='conflict_preserve_both';
 ELSIF rich OR jsonb_array_length(m.payload->'attachments')>0 THEN decision:='metadata_extension_required';
 ELSE decision:='same_plain_source';
 END IF;
 RETURN jsonb_build_object('state','ready','legacyId',p_legacy,'mobileId',p_mobile,'mobileRevision',m.revision,'legacyDigest',encode(sha256(convert_to(e::text,'UTF8')),'hex'),'mobileDigest',encode(sha256(convert_to(m.payload::text,'UTF8')),'hex'),'decision',decision,'writesAuthorized',false);
END $f$;
CREATE FUNCTION envelope_fixture.recheck_ticket(p_expected uuid,p_ticket jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
DECLARE now_ticket jsonb;
BEGIN
 IF envelope_fixture.uid() IS NULL OR envelope_fixture.uid() IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501'; END IF;
 IF jsonb_typeof(p_ticket) IS DISTINCT FROM 'object' OR p_ticket->>'state' IS DISTINCT FROM 'ready' OR p_ticket->'writesAuthorized' IS DISTINCT FROM 'false'::jsonb OR coalesce(p_ticket->>'legacyId','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('state','invalid'); END IF;
 now_ticket:=envelope_fixture.plan_ticket(p_expected,(p_ticket->>'legacyId')::uuid,p_ticket->>'mobileId');
 IF now_ticket->>'state'<>'ready' THEN RETURN jsonb_build_object('state','blocked','reason',now_ticket->>'state'); END IF;
 IF now_ticket IS DISTINCT FROM p_ticket THEN RETURN jsonb_build_object('state','stale'); END IF;
 RETURN jsonb_build_object('state','unchanged','writesAuthorized',false);
END $f$;
REVOKE ALL ON FUNCTION envelope_fixture.plan_ticket(uuid,uuid,text),envelope_fixture.recheck_ticket(uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION envelope_fixture.plan_ticket(uuid,uuid,text),envelope_fixture.recheck_ticket(uuid,jsonb) TO envelope_reader;
INSERT INTO envelope_fixture.ai_mobile_chat_records VALUES
('10000000-0000-4000-8000-000000000001','own-restored-id',7,false,false,'{"title":"Same title","model_id":"grok-4-6","messages":["Synthetic question","Synthetic answer"],"roles":["user","assistant"],"attachments":[]}'),
('10000000-0000-4000-8000-000000000002','own-restored-id',4,false,false,'{"title":"Same title","model_id":"gemini-2-5-flash-lite","messages":["FOREIGN_SENTINEL"],"roles":["user"],"attachments":[]}'),
('10000000-0000-4000-8000-000000000001','same-title-unlinked',1,false,false,'{"title":"Same title","model_id":"grok-4-6","messages":["Synthetic question","Synthetic answer"],"roles":["user","assistant"],"attachments":[]}');
INSERT INTO envelope_fixture.ai_sync_import_map VALUES
('10000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000001','chat','own-restored-id','20000000-0000-4000-8000-000000000001'),
('10000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000002','chat','own-restored-id','20000000-0000-4000-8000-000000000001'),
('10000000-0000-4000-8000-000000000002','70000000-0000-4000-8000-000000000001','chat','own-restored-id','20000000-0000-4000-8000-000000000002');
SET ROLE envelope_reader;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000001';r jsonb;BEGIN
 r:=envelope_fixture.plan_ticket(a,c,'own-restored-id');
 IF r->>'state'<>'ready' OR r->>'decision'<>'metadata_extension_required' OR r->>'legacyDigest' !~ '^[a-f0-9]{64}$' OR r->>'mobileDigest' !~ '^[a-f0-9]{64}$' OR r->>'mobileRevision'<>'7' OR r->'writesAuthorized' IS DISTINCT FROM 'false'::jsonb OR envelope_fixture.recheck_ticket(a,r)->>'state'<>'unchanged' THEN RAISE EXCEPTION 'ticket invalid'; END IF;
 IF r::text LIKE '%Synthetic question%' OR r::text LIKE '%FOREIGN_SENTINEL%' OR envelope_fixture.plan_ticket(a,c,'same-title-unlinked')->>'state'<>'unmapped' OR envelope_fixture.plan_ticket(a,'20000000-0000-4000-8000-000000000002','own-restored-id')->>'state'<>'not_found' THEN RAISE EXCEPTION 'content/identity leak'; END IF;
 PERFORM set_config('envelope_fixture.saved_ticket',r::text,false);
END $t$;
RESET ROLE;
UPDATE envelope_fixture.ai_messages SET content='Changed legacy answer' WHERE id='60000000-0000-4000-8000-000000000002';
SET ROLE envelope_reader;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';r jsonb:=current_setting('envelope_fixture.saved_ticket')::jsonb;BEGIN
 IF envelope_fixture.recheck_ticket(a,r)->>'state'<>'stale' THEN RAISE EXCEPTION 'legacy change not detected'; END IF;
END $t$;
RESET ROLE;
UPDATE envelope_fixture.ai_messages SET content='Synthetic answer' WHERE id='60000000-0000-4000-8000-000000000002';
SET ROLE envelope_reader;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';r jsonb:=current_setting('envelope_fixture.saved_ticket')::jsonb;BEGIN
 IF envelope_fixture.recheck_ticket(a,r)->>'state'<>'unchanged' OR envelope_fixture.recheck_ticket(a,jsonb_set(r,'{legacyDigest}',to_jsonb(repeat('0',64))))->>'state'<>'stale' THEN RAISE EXCEPTION 'digest tamper/reversion'; END IF;
END $t$;
RESET ROLE;
UPDATE envelope_fixture.ai_mobile_chat_records SET revision=8,payload=jsonb_set(payload,'{messages,1}',to_jsonb('Changed mobile answer'::text)) WHERE user_id='10000000-0000-4000-8000-000000000001' AND id='own-restored-id';
SET ROLE envelope_reader;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';c uuid:='20000000-0000-4000-8000-000000000001';BEGIN
 IF envelope_fixture.recheck_ticket(a,current_setting('envelope_fixture.saved_ticket')::jsonb)->>'state'<>'stale' OR envelope_fixture.plan_ticket(a,c,'own-restored-id')->>'decision'<>'conflict_preserve_both' THEN RAISE EXCEPTION 'mobile stale conflict'; END IF;
END $t$;
RESET ROLE;
UPDATE envelope_fixture.ai_mobile_chat_records SET deleted=true,payload=NULL WHERE user_id='10000000-0000-4000-8000-000000000001' AND id='own-restored-id';
SET ROLE envelope_reader;
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';BEGIN
 IF envelope_fixture.recheck_ticket(a,current_setting('envelope_fixture.saved_ticket')::jsonb)<>jsonb_build_object('state','blocked','reason','blocked_tombstone') THEN RAISE EXCEPTION 'tombstone replay'; END IF;
END $t$;
RESET ROLE;
INSERT INTO envelope_fixture.ai_sync_import_map VALUES('10000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000001','chat','same-title-unlinked','20000000-0000-4000-8000-000000000001');
SET ROLE envelope_reader;
DO $t$ BEGIN IF envelope_fixture.plan_ticket('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','own-restored-id')->>'state'<>'ambiguous' THEN RAISE EXCEPTION 'multiple IDs must refuse';END IF;END $t$;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
DO $t$ DECLARE b uuid:='10000000-0000-4000-8000-000000000002';r jsonb;BEGIN
 r:=envelope_fixture.plan_ticket(b,'20000000-0000-4000-8000-000000000002','own-restored-id');
 IF r->>'decision'<>'same_plain_source' OR r->>'mobileRevision'<>'4' OR r::text LIKE '%FOREIGN_SENTINEL%' THEN RAISE EXCEPTION 'second account ticket'; END IF;
 IF has_table_privilege(current_user,'envelope_fixture.ai_mobile_chat_records','INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'write privilege';END IF;
 RAISE NOTICE 'LEGACY_BRIDGE_TICKET_PASS exact mapping, bound digests/revision, conflict preservation, tombstone/ambiguity, no writes';
END $t$;RESET ROLE;
