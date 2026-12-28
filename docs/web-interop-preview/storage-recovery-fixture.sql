-- Synthetic source only; Docker PostgreSQL disposable recovery fixture.
DO $g$ BEGIN IF current_database()<>'ravdic_storage_recovery_source' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Fixture source only';END IF;END $g$;
CREATE SCHEMA recovery_fixture;
CREATE ROLE recovery_reader NOLOGIN;
CREATE FUNCTION recovery_fixture.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
CREATE TABLE recovery_fixture.chats(id uuid PRIMARY KEY,user_id uuid NOT NULL,title text NOT NULL);
CREATE TABLE recovery_fixture.messages(id uuid PRIMARY KEY,chat_id uuid NOT NULL REFERENCES recovery_fixture.chats(id) ON DELETE CASCADE,content text NOT NULL);
CREATE TABLE recovery_fixture.objects(bucket text NOT NULL,path text NOT NULL,user_id uuid NOT NULL,chat_id uuid NOT NULL REFERENCES recovery_fixture.chats(id) ON DELETE CASCADE,bytes bigint NOT NULL,sha256 text NOT NULL,PRIMARY KEY(bucket,path));
CREATE TABLE recovery_fixture.deletion_journal(seq bigint PRIMARY KEY,user_id uuid NOT NULL,chat_id uuid NOT NULL,bucket text NOT NULL,path text NOT NULL);
ALTER TABLE recovery_fixture.chats ENABLE ROW LEVEL SECURITY;ALTER TABLE recovery_fixture.messages ENABLE ROW LEVEL SECURITY;ALTER TABLE recovery_fixture.objects ENABLE ROW LEVEL SECURITY;ALTER TABLE recovery_fixture.deletion_journal ENABLE ROW LEVEL SECURITY;
CREATE POLICY own_chat ON recovery_fixture.chats FOR SELECT TO recovery_reader USING(user_id=(SELECT recovery_fixture.uid()));
CREATE POLICY own_message ON recovery_fixture.messages FOR SELECT TO recovery_reader USING(EXISTS(SELECT 1 FROM recovery_fixture.chats c WHERE c.id=chat_id AND c.user_id=(SELECT recovery_fixture.uid())));
CREATE POLICY own_object ON recovery_fixture.objects FOR SELECT TO recovery_reader USING(user_id=(SELECT recovery_fixture.uid()) AND EXISTS(SELECT 1 FROM recovery_fixture.chats c WHERE c.id=chat_id AND c.user_id=(SELECT recovery_fixture.uid())));
REVOKE ALL ON SCHEMA recovery_fixture FROM PUBLIC;GRANT USAGE ON SCHEMA recovery_fixture TO recovery_reader;GRANT SELECT ON recovery_fixture.chats,recovery_fixture.messages,recovery_fixture.objects TO recovery_reader;
INSERT INTO recovery_fixture.chats VALUES
('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','Synthetic A keep'),
('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','Synthetic A delete'),
('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000002','Synthetic B keep');
INSERT INTO recovery_fixture.messages VALUES
('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','KEEP_A'),
('30000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','DELETE_A'),
('30000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000003','KEEP_B');
INSERT INTO recovery_fixture.objects SELECT 'chat-attachments',user_id::text||'/chat/'||id::text||'/40000000-0000-4000-8000-00000000000'||idx::text||'.bin',user_id,id,octet_length(content),encode(sha256(convert_to(content,'UTF8')),'hex')
FROM (SELECT c.id,c.user_id,m.content,row_number() OVER(ORDER BY c.id) idx FROM recovery_fixture.chats c JOIN recovery_fixture.messages m ON m.chat_id=c.id) q;
