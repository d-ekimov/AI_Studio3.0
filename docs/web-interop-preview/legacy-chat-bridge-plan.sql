-- Disposable native PostgreSQL rehearsal, NOT a production migration.
-- No user text selected or moved. All identities below are synthetic.
DO $g$ BEGIN IF current_database()<>'ravdic_legacy_bridge_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable local fixture required'; END IF; END $g$;
CREATE SCHEMA bridge_fixture;
CREATE TABLE bridge_fixture.ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL);
CREATE TABLE bridge_fixture.ai_messages(id uuid PRIMARY KEY,chat_id uuid NOT NULL REFERENCES bridge_fixture.ai_chats(id),attachments jsonb,research_job_id uuid,citations jsonb);
CREATE TABLE bridge_fixture.ai_mobile_chat_records(user_id uuid NOT NULL,id text NOT NULL,revision bigint NOT NULL,deleted boolean NOT NULL,deleting boolean NOT NULL,PRIMARY KEY(user_id,id));
CREATE TABLE bridge_fixture.ai_sync_import_map(user_id uuid NOT NULL,source_namespace uuid NOT NULL,entity_kind text NOT NULL,local_id text NOT NULL,target_id uuid NOT NULL,PRIMARY KEY(user_id,source_namespace,entity_kind,local_id));
-- This operator-only plan is read-only and deliberately does not migrate or guess equivalence.
CREATE FUNCTION bridge_fixture.plan(p_owner uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$
WITH legacy AS(
 SELECT c.id FROM bridge_fixture.ai_chats c WHERE c.user_id=p_owner
), links AS(
 SELECT DISTINCT c.id AS legacy_id,m.id AS mobile_id,m.revision,m.deleted,m.deleting
 FROM legacy c JOIN bridge_fixture.ai_mobile_chat_records m ON m.user_id=p_owner AND (
 m.id=c.id::text OR m.id='cloud-'||c.id::text OR EXISTS(
 SELECT 1 FROM bridge_fixture.ai_sync_import_map x WHERE x.user_id=p_owner AND x.entity_kind='chat' AND x.local_id=m.id AND x.target_id=c.id))
), reused AS(
 SELECT mobile_id FROM links GROUP BY mobile_id HAVING count(DISTINCT legacy_id)>1
), info AS(
 SELECT c.id, count(l.mobile_id) AS links, bool_or(l.deleted OR l.deleting) AS has_tombstone,
 bool_or(l.mobile_id IN(SELECT mobile_id FROM reused)) AS shared,coalesce(jsonb_agg(jsonb_build_object('id',l.mobile_id,'revision',l.revision,'deleted',l.deleted,'deleting',l.deleting) ORDER BY l.mobile_id) FILTER(WHERE l.mobile_id IS NOT NULL),'[]'::jsonb) AS matches
 FROM legacy c LEFT JOIN links l ON l.legacy_id=c.id GROUP BY c.id
), features AS(
 SELECT c.id,count(m.id) AS messages,
 count(m.id) FILTER(WHERE m.attachments IS NOT NULL AND m.attachments<>'null'::jsonb AND m.attachments<>'[]'::jsonb) AS with_attachment_metadata,
 count(m.id) FILTER(WHERE m.research_job_id IS NOT NULL OR (m.citations IS NOT NULL AND m.citations<>'null'::jsonb AND m.citations<>'[]'::jsonb)) AS with_research_metadata
 FROM legacy c LEFT JOIN bridge_fixture.ai_messages m ON m.chat_id=c.id GROUP BY c.id
), classified AS(
 SELECT i.id,CASE WHEN i.links>1 OR coalesce(i.shared,false) THEN 'ambiguous' WHEN i.links=0 THEN 'unmapped' WHEN i.has_tombstone THEN 'blocked_tombstone' ELSE 'linked' END AS state,
 i.matches,f.messages,f.with_attachment_metadata,f.with_research_metadata
 FROM info i JOIN features f USING(id)
)
SELECT jsonb_build_object('rows',coalesce(jsonb_agg(jsonb_build_object('legacyId',id,'state',state,'matches',matches,'messageCount',messages,'attachmentMetadataCount',with_attachment_metadata,'researchMetadataCount',with_research_metadata) ORDER BY id),'[]'::jsonb),
 'unlinkedMobileCount',(SELECT count(*) FROM bridge_fixture.ai_mobile_chat_records m WHERE m.user_id=p_owner AND NOT EXISTS(SELECT 1 FROM links l WHERE l.mobile_id=m.id)),
 'writesAuthorized',false) FROM classified
$f$;
REVOKE ALL ON SCHEMA bridge_fixture FROM PUBLIC;
REVOKE ALL ON FUNCTION bridge_fixture.plan(uuid) FROM PUBLIC;

DO $t$
DECLARE a uuid:='10000000-0000-4000-8000-000000000001';b uuid:='10000000-0000-4000-8000-000000000002';
 c1 uuid:='20000000-0000-4000-8000-000000000001';c2 uuid:='20000000-0000-4000-8000-000000000002';c3 uuid:='20000000-0000-4000-8000-000000000003';c4 uuid:='20000000-0000-4000-8000-000000000004';c5 uuid:='20000000-0000-4000-8000-000000000005';c6 uuid:='20000000-0000-4000-8000-000000000006';cb uuid:='20000000-0000-4000-8000-000000000007';
 ns uuid:='30000000-0000-4000-8000-000000000001';ns2 uuid:='30000000-0000-4000-8000-000000000002'; out jsonb; rec jsonb;
BEGIN
 INSERT INTO bridge_fixture.ai_chats VALUES(c1,a),(c2,a),(c3,a),(c4,a),(c5,a),(c6,a),(cb,b);
 INSERT INTO bridge_fixture.ai_mobile_chat_records VALUES(a,c1::text,3,false,false),(a,'mapped-2',2,false,false),(a,'cloud-'||c3::text,5,true,false),(a,c4::text,2,false,false),(a,'cloud-'||c4::text,3,false,false),(a,'shared',1,false,false),(a,'unlinked-mobile',1,false,false),(b,c2::text,1,false,false),(b,cb::text,1,false,false);
 INSERT INTO bridge_fixture.ai_sync_import_map VALUES(a,ns,'chat','mapped-2',c2),(a,ns2,'chat','mapped-2',c2),(a,ns,'chat','shared',c5),(a,ns2,'chat','shared',c6),(b,ns,'chat','mapped-2',c1),(a,ns,'project','unlinked-mobile',c1);
 INSERT INTO bridge_fixture.ai_messages VALUES('40000000-0000-4000-8000-000000000001',c2,'[{"metadata":true}]',NULL,NULL),('40000000-0000-4000-8000-000000000002',c2,NULL,'50000000-0000-4000-8000-000000000001','[]'),('40000000-0000-4000-8000-000000000003',cb,'[]',NULL,NULL);
 out:=bridge_fixture.plan(a);
 IF jsonb_array_length(out->'rows')<>6 OR (out->>'unlinkedMobileCount')::int<>1 OR (out->>'writesAuthorized')::boolean THEN RAISE EXCEPTION 'Owner scope/capability drift';END IF;
 IF (SELECT x->>'state' FROM jsonb_array_elements(out->'rows') x WHERE x->>'legacyId'=c1::text)<>'linked' THEN RAISE EXCEPTION 'Exact UUID mapping';END IF;
 SELECT x INTO rec FROM jsonb_array_elements(out->'rows') x WHERE x->>'legacyId'=c2::text;
 IF rec->>'state'<>'linked' OR jsonb_array_length(rec->'matches')<>1 OR (rec->>'messageCount')::int<>2 OR (rec->>'attachmentMetadataCount')::int<>1 OR (rec->>'researchMetadataCount')::int<>1 THEN RAISE EXCEPTION 'Explicit mapping / metadata flags';END IF;
 IF (SELECT x->>'state' FROM jsonb_array_elements(out->'rows') x WHERE x->>'legacyId'=c3::text)<>'blocked_tombstone' THEN RAISE EXCEPTION 'Tombstone not blocked';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(out->'rows') x WHERE x->>'legacyId' IN(c4::text,c5::text,c6::text) AND x->>'state'<>'ambiguous') THEN RAISE EXCEPTION 'Ambiguous mapping not blocked';END IF;
 IF jsonb_array_length(bridge_fixture.plan(b)->'rows')<>1 OR EXISTS(SELECT 1 FROM jsonb_array_elements(bridge_fixture.plan(b)->'rows') x WHERE x->>'legacyId'<>cb::text) THEN RAISE EXCEPTION 'Foreign legacy chat';END IF;
 INSERT INTO bridge_fixture.ai_chats VALUES('20000000-0000-4000-8000-000000000008',a);
 out:=bridge_fixture.plan(a);IF (SELECT x->>'state' FROM jsonb_array_elements(out->'rows') x WHERE x->>'legacyId'='20000000-0000-4000-8000-000000000008')<>'unmapped' THEN RAISE EXCEPTION 'Unmapped false match';END IF;
 RAISE NOTICE 'LEGACY_BRIDGE_METADATA_PASS exact IDs, duplicate map dedupe, cross-account, tombstones, ambiguity, unmapped, attachment/research flags, no writes';
END $t$;
