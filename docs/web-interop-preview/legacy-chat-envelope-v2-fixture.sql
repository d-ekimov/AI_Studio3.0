-- Disposable native PostgreSQL fixture only. No production DDL, auth secrets or user data.
DO $guard$ BEGIN IF current_database()<>'ravdic_lossless_bridge_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable local socket fixture required'; END IF; END $guard$;
SET timezone='UTC';
CREATE SCHEMA envelope_fixture;
CREATE ROLE envelope_reader NOLOGIN;
CREATE FUNCTION envelope_fixture.uid() RETURNS uuid LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$
 SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$f$;
CREATE TABLE envelope_fixture.ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL,title text NOT NULL,model text NOT NULL,created_at timestamptz NOT NULL,updated_at timestamptz NOT NULL);
CREATE TABLE envelope_fixture.research_jobs(id uuid PRIMARY KEY,user_id uuid NOT NULL,chat_id uuid REFERENCES envelope_fixture.ai_chats(id));
CREATE TABLE envelope_fixture.research_sources(id uuid PRIMARY KEY,job_id uuid NOT NULL REFERENCES envelope_fixture.research_jobs(id),url text NOT NULL,label text NOT NULL);
CREATE TABLE envelope_fixture.ai_messages(id uuid PRIMARY KEY,chat_id uuid NOT NULL REFERENCES envelope_fixture.ai_chats(id),role text NOT NULL,content text NOT NULL,created_at timestamptz NOT NULL,attachments jsonb NOT NULL DEFAULT '[]',research_job_id uuid REFERENCES envelope_fixture.research_jobs(id),citations jsonb NOT NULL DEFAULT '[]');
CREATE TABLE envelope_fixture.storage_objects(bucket_id text NOT NULL,name text NOT NULL,metadata jsonb NOT NULL,PRIMARY KEY(bucket_id,name));
CREATE INDEX ON envelope_fixture.ai_messages(chat_id,created_at,id);
CREATE INDEX ON envelope_fixture.research_sources(job_id,id);
ALTER TABLE envelope_fixture.ai_chats ENABLE ROW LEVEL SECURITY;
ALTER TABLE envelope_fixture.ai_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE envelope_fixture.research_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE envelope_fixture.research_sources ENABLE ROW LEVEL SECURITY;
ALTER TABLE envelope_fixture.storage_objects ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_chats ON envelope_fixture.ai_chats FOR SELECT TO envelope_reader USING(user_id=(SELECT envelope_fixture.uid()));
CREATE POLICY own_messages ON envelope_fixture.ai_messages FOR SELECT TO envelope_reader USING(EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id=chat_id AND c.user_id=(SELECT envelope_fixture.uid())));
CREATE POLICY own_jobs ON envelope_fixture.research_jobs FOR SELECT TO envelope_reader USING(user_id=(SELECT envelope_fixture.uid()) AND EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id=chat_id AND c.user_id=(SELECT envelope_fixture.uid())));
CREATE POLICY own_sources ON envelope_fixture.research_sources FOR SELECT TO envelope_reader USING(EXISTS(SELECT 1 FROM envelope_fixture.research_jobs j WHERE j.id=job_id AND j.user_id=(SELECT envelope_fixture.uid())));
CREATE POLICY own_objects ON envelope_fixture.storage_objects FOR SELECT TO envelope_reader USING(bucket_id='chat-attachments' AND split_part(name,'/',1)=(SELECT envelope_fixture.uid())::text AND split_part(name,'/',2)='chat' AND array_length(string_to_array(name,'/'),1)=4 AND EXISTS(SELECT 1 FROM envelope_fixture.ai_chats c WHERE c.id::text=split_part(name,'/',3) AND c.user_id=(SELECT envelope_fixture.uid())));
REVOKE ALL ON SCHEMA envelope_fixture FROM PUBLIC;
GRANT USAGE ON SCHEMA envelope_fixture TO envelope_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA envelope_fixture TO envelope_reader;
REVOKE ALL ON FUNCTION envelope_fixture.uid() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION envelope_fixture.uid() TO envelope_reader;
-- Proposed read-only v2 envelope. A single stable SQL snapshot; no flattened legacy model aliases,
-- no storage bytes, payment records, research job creation, import, delete or sync mutation.
CREATE FUNCTION envelope_fixture.read_v2(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
DECLARE u uuid:=envelope_fixture.uid(); c envelope_fixture.ai_chats%ROWTYPE; m envelope_fixture.ai_messages%ROWTYPE; a jsonb; x jsonb; total bigint; n bigint; path text; size numeric; mime text; out jsonb;
BEGIN
 IF u IS NULL OR u IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501'; END IF;
 SELECT * INTO c FROM envelope_fixture.ai_chats WHERE id=p_chat AND user_id=u;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found'); END IF;
 IF length(c.title)>200 OR length(btrim(c.title))=0 OR length(c.model)>120 OR length(btrim(c.model))=0 THEN RETURN jsonb_build_object('state','unsupported_content'); END IF;
 SELECT count(*),coalesce(sum(octet_length(content)::bigint+octet_length(attachments::text)+octet_length(citations::text)),0) INTO n,total FROM envelope_fixture.ai_messages WHERE chat_id=c.id;
 IF n>500 OR total>1000000 THEN RETURN jsonb_build_object('state','restore_limit'); END IF;
 IF n=0 THEN RETURN jsonb_build_object('state','unsupported_content'); END IF;
 FOR m IN SELECT * FROM envelope_fixture.ai_messages WHERE chat_id=c.id ORDER BY created_at,id LOOP
  IF m.role NOT IN ('user','assistant') OR length(m.content)>100000 OR length(btrim(m.content))=0 OR jsonb_typeof(m.attachments) IS DISTINCT FROM 'array' OR jsonb_typeof(m.citations) IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('state','unsupported_content'); END IF;
  IF jsonb_array_length(m.attachments)>4 OR jsonb_array_length(m.citations)>60 OR (m.role<>'user' AND jsonb_array_length(m.attachments)>0) THEN RETURN jsonb_build_object('state','unsupported_content'); END IF;
  total:=0;
  FOR a IN SELECT value FROM jsonb_array_elements(m.attachments) LOOP
   IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR jsonb_typeof(a->'path') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'mime') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'size') IS DISTINCT FROM 'number' THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   path:=a->>'path'; mime:=a->>'mime'; size:=(a->>'size')::numeric;
   IF length(a->>'name') NOT BETWEEN 1 AND 255 OR length(mime) NOT BETWEEN 1 AND 150 OR size<>trunc(size) OR size NOT BETWEEN 1 AND 10485760 OR array_length(string_to_array(path,'/'),1) IS DISTINCT FROM 4 OR split_part(path,'/',1) IS DISTINCT FROM u::text OR split_part(path,'/',2)<>'chat' OR split_part(path,'/',3) IS DISTINCT FROM c.id::text OR split_part(path,'/',4) IN ('','.','..') THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   IF NOT EXISTS(SELECT 1 FROM envelope_fixture.storage_objects o WHERE o.bucket_id='chat-attachments' AND o.name=path AND o.metadata->>'mimetype'=mime AND CASE WHEN o.metadata->>'size' ~ '^[0-9]{1,8}$' THEN (o.metadata->>'size')::numeric=size ELSE false END) THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   total:=total+size::bigint;
  END LOOP;
  IF total>20971520 OR (SELECT count(DISTINCT value->>'path') FROM jsonb_array_elements(m.attachments))<>jsonb_array_length(m.attachments) THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
  IF m.research_job_id IS NULL THEN
   IF jsonb_array_length(m.citations)>0 THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
  ELSE
   IF NOT EXISTS(SELECT 1 FROM envelope_fixture.research_jobs j WHERE j.id=m.research_job_id AND j.chat_id=c.id AND j.user_id=u) THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   FOR x IN SELECT value FROM jsonb_array_elements(m.citations) LOOP
    IF jsonb_typeof(x) IS DISTINCT FROM 'object' OR NOT EXISTS(SELECT 1 FROM envelope_fixture.research_sources s WHERE s.job_id=m.research_job_id AND s.id::text=x->>'source_id' AND s.url=x->>'url' AND s.label=x->>'label') THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   END LOOP;
  END IF;
 END LOOP;
 SELECT jsonb_build_object('state','ready','version',2,'readOnly',true,'chat',jsonb_build_object('id',c.id,'title',c.title,'model',c.model,'created_at',c.created_at,'updated_at',c.updated_at),'messages',jsonb_agg(jsonb_build_object('id',m2.id,'chat_id',m2.chat_id,'role',m2.role,'content',m2.content,'created_at',m2.created_at,'attachments',m2.attachments,'research_job_id',m2.research_job_id,'citations',m2.citations) ORDER BY m2.created_at,m2.id)) INTO out FROM envelope_fixture.ai_messages m2 WHERE m2.chat_id=c.id;
 IF octet_length(out::text)>1000000 THEN RETURN jsonb_build_object('state','restore_limit'); END IF;
 RETURN out;
END $f$;
REVOKE ALL ON FUNCTION envelope_fixture.read_v2(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION envelope_fixture.read_v2(uuid,uuid) TO envelope_reader;
-- Synthetic users A/B with same title, distinct UUIDs, identical timestamps and incompatible refs.
INSERT INTO envelope_fixture.ai_chats VALUES
('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','Same title','grok-4-6','2026-01-01T00:00:00.123456Z','2026-01-01T00:01:00.654321Z'),
('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','Same title','gemini-2-5-flash-lite','2026-01-01T00:00:00Z','2026-01-01T00:00:00Z');
INSERT INTO envelope_fixture.research_jobs VALUES('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001'),('30000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002');
INSERT INTO envelope_fixture.research_sources VALUES('40000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','https://example.invalid/a','S1'),('40000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000002','https://example.invalid/b','S1');
INSERT INTO envelope_fixture.storage_objects VALUES('chat-attachments','10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000001/50000000-0000-4000-8000-000000000001.png','{"size":16,"mimetype":"image/png"}'),('chat-attachments','10000000-0000-4000-8000-000000000002/chat/20000000-0000-4000-8000-000000000002/50000000-0000-4000-8000-000000000002.png','{"size":16,"mimetype":"image/png"}');
INSERT INTO envelope_fixture.ai_messages VALUES
('60000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','assistant','Synthetic answer','2026-01-01T00:00:01.123456Z','[]','30000000-0000-4000-8000-000000000001','[{"source_id":"40000000-0000-4000-8000-000000000001","url":"https://example.invalid/a","label":"S1","extra":"preserve"}]'),
('60000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','user','Synthetic question','2026-01-01T00:00:01.123456Z','[{"path":"10000000-0000-4000-8000-000000000001/chat/20000000-0000-4000-8000-000000000001/50000000-0000-4000-8000-000000000001.png","name":"sample.png","mime":"image/png","size":16,"extra":"preserve"}]',NULL,'[]'),
('60000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002','user','FOREIGN_SENTINEL','2026-01-01T00:00:00Z','[]',NULL,'[]');
SET ROLE envelope_reader;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
DO $t$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';b uuid:='10000000-0000-4000-8000-000000000002';ca uuid:='20000000-0000-4000-8000-000000000001';cb uuid:='20000000-0000-4000-8000-000000000002';r jsonb; BEGIN
 r:=envelope_fixture.read_v2(a,ca);
 IF r->>'state'<>'ready' OR r->>'version'<>'2' OR r->>'readOnly'<>'true' OR r->'chat'->>'model'<>'grok-4-6' OR jsonb_array_length(r->'messages')<>2 OR r->'messages'->0->>'id'<>'60000000-0000-4000-8000-000000000001' OR r->'messages'->1->>'id'<>'60000000-0000-4000-8000-000000000002' OR r->'messages'->0->'attachments'->0->>'extra'<>'preserve' OR r->'messages'->1->'citations'->0->>'extra'<>'preserve' OR r->'messages'->1->>'research_job_id'<>'30000000-0000-4000-8000-000000000001' OR r->'messages'->0->>'created_at' NOT LIKE '%123456%' OR r::text LIKE '%FOREIGN_SENTINEL%' THEN RAISE EXCEPTION 'lossless snapshot incorrect'; END IF;
 IF envelope_fixture.read_v2(a,cb)<>jsonb_build_object('state','not_found') THEN RAISE EXCEPTION 'foreign chat disclosed'; END IF;
 BEGIN PERFORM envelope_fixture.read_v2(b,cb); RAISE EXCEPTION 'wrong expected account allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF has_table_privilege(current_user,'envelope_fixture.ai_messages','INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'unexpected write privilege'; END IF;
END $t$;
RESET ROLE;
-- Deliberately corrupt metadata in synthetic fixture as operator; read must refuse entire envelope.
UPDATE envelope_fixture.ai_messages SET attachments=jsonb_set(attachments,'{0,path}',to_jsonb('10000000-0000-4000-8000-000000000002/chat/20000000-0000-4000-8000-000000000002/50000000-0000-4000-8000-000000000002.png'::text)) WHERE id='60000000-0000-4000-8000-000000000001';
SET ROLE envelope_reader;
DO $t$ BEGIN IF envelope_fixture.read_v2('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001')<>jsonb_build_object('state','reference_conflict') THEN RAISE EXCEPTION 'foreign attachment must refuse entire envelope'; END IF; END $t$;
RESET ROLE;
UPDATE envelope_fixture.ai_messages SET attachments='[]' WHERE id='60000000-0000-4000-8000-000000000001';
UPDATE envelope_fixture.ai_messages SET research_job_id='30000000-0000-4000-8000-000000000002' WHERE id='60000000-0000-4000-8000-000000000002';
SET ROLE envelope_reader;
DO $t$ BEGIN IF envelope_fixture.read_v2('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001')<>jsonb_build_object('state','reference_conflict') THEN RAISE EXCEPTION 'foreign research must refuse entire envelope'; END IF; END $t$;
RESET ROLE;
UPDATE envelope_fixture.ai_messages SET content=repeat('x',1000001) WHERE id='60000000-0000-4000-8000-000000000001';
SET ROLE envelope_reader;
DO $t$ BEGIN IF envelope_fixture.read_v2('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001')<>jsonb_build_object('state','restore_limit') THEN RAISE EXCEPTION 'unbounded envelope'; END IF; END $t$;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
DO $t$ BEGIN IF envelope_fixture.read_v2('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002')->'messages'->0->>'content'<>'FOREIGN_SENTINEL' OR envelope_fixture.read_v2('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001')<>jsonb_build_object('state','not_found') THEN RAISE EXCEPTION 'second account isolation';END IF; RAISE NOTICE 'LOSSLESS_LEGACY_ENVELOPE_PASS exact IDs, chronology, refs, no partial, bounds, isolation, readonly'; END $t$;
RESET ROLE;
