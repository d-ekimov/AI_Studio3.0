-- Isolated fixture for exact relevant production auth/session and storage metadata.
DO $g$ BEGIN IF current_database()<>'sync_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable socket fixture required';END IF;END $g$;
ALTER TABLE auth.users ADD COLUMN deleted_at timestamptz,ADD COLUMN banned_until timestamptz;
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),oauth_client_id uuid,not_after timestamptz,aal text);
INSERT INTO auth.sessions VALUES('11111111-1111-4111-8111-111111111119','11111111-1111-4111-8111-111111111111',NULL,NULL,'aal1'),('22222222-2222-4222-8222-222222222229','22222222-2222-4222-8222-222222222222',NULL,NULL,'aal1');
CREATE SCHEMA ravdic_mobile_session_gate_private;
CREATE FUNCTION ravdic_mobile_session_gate_private.applies(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION ravdic_mobile_session_gate_private.current_account(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION public.ai_mobile_chat_cloud_authorized_v1(p_expected_user uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT auth.uid() IS NOT NULL AND auth.uid()=p_expected_user
 AND EXISTS(SELECT 1 FROM auth.users u WHERE u.id=p_expected_user AND NOT coalesce(u.is_anonymous,false) AND (u.email_confirmed_at IS NOT NULL OR u.phone_confirmed_at IS NOT NULL))
 AND (NOT EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=p_expected_user AND f.status::text='verified') OR coalesce(auth.jwt()->>'aal','')='aal2')
 AND (NOT ravdic_mobile_session_gate_private.applies(auth.uid()) OR ravdic_mobile_session_gate_private.current_account(p_expected_user));
$f$;
REVOKE ALL ON FUNCTION public.ai_mobile_chat_cloud_authorized_v1(uuid) FROM PUBLIC,anon,authenticated;
ALTER TABLE storage.objects ADD COLUMN metadata jsonb;
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA storage TO authenticated;
GRANT SELECT ON storage.objects TO authenticated;
CREATE POLICY obj_read ON storage.objects FOR SELECT TO authenticated USING(bucket_id='chat-attachments' AND split_part(name,'/',1)=auth.uid()::text AND split_part(name,'/',2)='chat' AND EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id::text=split_part(name,'/',3) AND c.user_id=auth.uid()));
INSERT INTO storage.objects(bucket_id,name,metadata) VALUES('chat-attachments','11111111-1111-4111-8111-111111111111/chat/11111111-1111-4111-8111-111111111113/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa.png','{"size":16,"mimetype":"image/png"}');
INSERT INTO public.research_jobs(id,user_id,chat_id,request_id,query,mode,budget) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','11111111-1111-4111-8111-111111111111','11111111-1111-4111-8111-111111111113','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2','synthetic','web',2);
INSERT INTO public.research_sources(id,job_id,label,url,title,content) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','S1','https://example.invalid/a','synthetic','synthetic');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
INSERT INTO public.ai_messages(id,chat_id,role,content,attachments) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa4','11111111-1111-4111-8111-111111111113','user','Synthetic question','[{"path":"11111111-1111-4111-8111-111111111111/chat/11111111-1111-4111-8111-111111111113/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa.png","size":16,"mime":"image/png","name":"fixture.png"}]');
INSERT INTO public.ai_messages(id,chat_id,role,content,research_job_id,citations) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa5','11111111-1111-4111-8111-111111111113','assistant','Synthetic answer','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','[{"source_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3","label":"S1","url":"https://example.invalid/a"}]');
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
INSERT INTO public.ai_messages(id,chat_id,role,content) VALUES('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','22222222-2222-4222-8222-222222222224','user','FOREIGN_FIXTURE');
RESET ROLE;
