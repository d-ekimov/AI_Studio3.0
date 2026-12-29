-- Isolated PostgreSQL only. No provider, real user, Storage service or production connection.
\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE SCHEMA auth;
CREATE SCHEMA storage;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE TABLE public.ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),title text NOT NULL,model text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.ai_messages(id uuid PRIMARY KEY,chat_id uuid NOT NULL REFERENCES public.ai_chats(id) ON DELETE CASCADE,role text NOT NULL,content text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),attachments jsonb NOT NULL DEFAULT '[]',research_job_id uuid,citations jsonb NOT NULL DEFAULT '[]');
CREATE TABLE public.ai_mobile_chat_records(user_id uuid REFERENCES auth.users(id),id text,revision bigint NOT NULL,deleted boolean NOT NULL DEFAULT false,deleting boolean NOT NULL DEFAULT false,payload jsonb,updated_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(user_id,id));
CREATE TABLE public.research_jobs(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),chat_id uuid,multi_chat_id uuid,status text NOT NULL);
CREATE TABLE storage.objects(id uuid PRIMARY KEY,bucket_id text NOT NULL,name text NOT NULL);
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_old_policy ON storage.objects FOR ALL TO authenticated USING(true) WITH CHECK(true);
GRANT USAGE ON SCHEMA storage TO authenticated,service_role;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ai_chats,public.ai_messages,public.ai_mobile_chat_records,public.research_jobs,storage.objects TO authenticated,service_role;
INSERT INTO auth.users VALUES('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
INSERT INTO public.ai_chats(id,user_id,title,model) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','initial A','synthetic'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','22222222-2222-4222-8222-222222222222','initial B','synthetic');
INSERT INTO public.ai_messages(id,chat_id,role,content) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','user','fixture A'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','user','fixture B');
INSERT INTO public.ai_mobile_chat_records(user_id,id,revision,payload) VALUES('11111111-1111-4111-8111-111111111111','local-a',1,'{}');
INSERT INTO public.research_jobs VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',NULL,'waiting'),('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3','11111111-1111-4111-8111-111111111111',NULL,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa4','waiting');
INSERT INTO storage.objects VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa5','chat-attachments','11111111-1111-4111-8111-111111111111/chat/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/a'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb5','chat-attachments','22222222-2222-4222-8222-222222222222/chat/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/b');

-- Mock only strict active-session gate already separately tested against actual closed preview.
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $f$ SELECT nullif(current_setting('fixture.requester',true),'')::uuid $f$;
CREATE SCHEMA ravdic_legacy_envelope_private;
CREATE FUNCTION ravdic_legacy_envelope_private.assert_owner(p_expected uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN IF p_expected IS DISTINCT FROM auth.uid() OR current_setting('fixture.valid_session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'denied' USING ERRCODE='42501'; END IF;RETURN p_expected;END $f$;
ALTER TABLE public.ai_chats ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_old_owner ON public.ai_chats FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());

-- Existing strict legacy validator is separately tested; this mock checks chaining and exact payload.
ALTER TABLE public.ai_messages ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_old_message_owner ON public.ai_messages FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid()));
CREATE FUNCTION public.ai_legacy_chat_envelope_v2(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE payload jsonb;
BEGIN
 IF p_expected IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION 'denied' USING ERRCODE='42501';END IF;
 SELECT jsonb_agg(jsonb_build_object('id',m.id,'content',m.content) ORDER BY m.id) INTO payload FROM public.ai_messages m WHERE m.chat_id=p_chat;
 IF payload IS NULL THEN RETURN jsonb_build_object('state','unsupported_content');END IF;
 RETURN jsonb_build_object('state','ready','version',2,'messages',payload);
END $f$;
REVOKE ALL ON FUNCTION public.ai_legacy_chat_envelope_v2(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ai_legacy_chat_envelope_v2(uuid,uuid) TO authenticated;
GRANT USAGE ON SCHEMA auth TO authenticated;

ALTER TABLE auth.users ADD COLUMN deleted_at timestamptz,ADD COLUMN is_anonymous boolean NOT NULL DEFAULT false,ADD COLUMN banned_until timestamptz,ADD COLUMN email_confirmed_at timestamptz,ADD COLUMN phone_confirmed_at timestamptz;
UPDATE auth.users SET email_confirmed_at=now();
CREATE TABLE ravdic_legacy_envelope_private.control(singleton boolean PRIMARY KEY,mode text NOT NULL);
INSERT INTO ravdic_legacy_envelope_private.control VALUES(true,'pilot');
CREATE TABLE ravdic_legacy_envelope_private.pilot_accounts(user_id uuid PRIMARY KEY);
INSERT INTO ravdic_legacy_envelope_private.pilot_accounts VALUES('11111111-1111-4111-8111-111111111111');
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid NOT NULL,oauth_client_id uuid,not_after timestamptz,aal text NOT NULL);
CREATE TABLE auth.mfa_factors(user_id uuid NOT NULL,status text NOT NULL);
INSERT INTO auth.sessions VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','11111111-1111-4111-8111-111111111111',NULL,now()+interval '1 hour','aal2');
INSERT INTO auth.mfa_factors VALUES('11111111-1111-4111-8111-111111111111','verified');

CREATE TABLE storage.buckets(id text PRIMARY KEY,public boolean NOT NULL,versioning_status text NOT NULL);
INSERT INTO storage.buckets VALUES('chat-attachments',false,'DISABLED');
ALTER TABLE storage.objects ADD COLUMN version text,ADD COLUMN archived_at timestamptz,ADD COLUMN is_versioned boolean NOT NULL DEFAULT false,ADD COLUMN is_delete_marker boolean NOT NULL DEFAULT false;
CREATE TABLE public.multi_ai_messages(id uuid PRIMARY KEY,research_job_id uuid REFERENCES public.research_jobs(id));
ALTER TABLE public.research_jobs ADD FOREIGN KEY(chat_id) REFERENCES public.ai_chats(id) ON DELETE CASCADE;
ALTER TABLE public.ai_messages ADD FOREIGN KEY(research_job_id) REFERENCES public.research_jobs(id);
CREATE TABLE public.research_calls(id uuid PRIMARY KEY,job_id uuid REFERENCES public.research_jobs(id) ON DELETE SET NULL,user_id uuid NOT NULL,step_key text NOT NULL,result jsonb,usage jsonb,actual numeric,status text NOT NULL);
CREATE TABLE public.research_sources(id uuid PRIMARY KEY,job_id uuid NOT NULL REFERENCES public.research_jobs(id) ON DELETE CASCADE);
CREATE TABLE public.research_events(id uuid PRIMARY KEY,job_id uuid NOT NULL REFERENCES public.research_jobs(id) ON DELETE CASCADE);
ALTER TABLE public.research_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.research_calls ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.research_calls TO service_role;

ALTER TABLE storage.objects ADD COLUMN metadata jsonb NOT NULL DEFAULT '{}';
ALTER TABLE public.research_sources ADD COLUMN label text,ADD COLUMN url text;

INSERT INTO auth.users(id) VALUES('33333333-3333-4333-8333-333333333333');
CREATE FUNCTION public.ai_mobile_chat_cloud_authorized_v1(p_expected_user uuid) RETURNS boolean LANGUAGE sql STABLE AS $f$ SELECT p_expected_user=auth.uid() AND current_setting('fixture.valid_session',true)='yes' $f$;
-- Exact old public column shapes and FK behavior from metadata, no real rows.
CREATE TABLE public.ai_projects(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,name text NOT NULL,description text NOT NULL DEFAULT '',state text NOT NULL DEFAULT 'В работе',icon text NOT NULL DEFAULT '✧',color text NOT NULL DEFAULT 'purple-bg',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.ai_tasks(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,project_id uuid REFERENCES public.ai_projects(id) ON DELETE SET NULL,title text NOT NULL,description text NOT NULL DEFAULT '',done boolean NOT NULL DEFAULT false,tag text NOT NULL DEFAULT 'Новая',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.ai_projects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_tasks ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ai_projects,public.ai_tasks TO authenticated,service_role;
CREATE POLICY fixture_project_owner ON public.ai_projects FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY fixture_task_owner ON public.ai_tasks FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid() AND (project_id IS NULL OR EXISTS(SELECT 1 FROM public.ai_projects p WHERE p.id=project_id AND p.user_id=auth.uid())));
INSERT INTO public.ai_projects(id,user_id,name,description,state,icon,color) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01','11111111-1111-4111-8111-111111111111','Existing web project','Existing desc','Идея','✦','blue-bg'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01','22222222-2222-4222-8222-222222222222','Other project','other','В работе','✧','purple-bg');
INSERT INTO public.ai_tasks(id,user_id,title,description,tag) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02','11111111-1111-4111-8111-111111111111','Same title','task note','Existing tag'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb02','22222222-2222-4222-8222-222222222222','Other task','','Other');
\ir ../../supabase/drafts/ai-mobile-workspace-primary-v1.sql
\ir ../../supabase/drafts/ai-mobile-workspace-templates-v1.sql
INSERT INTO public.ai_mobile_workspace_records(user_id,kind,revision,mutation_id,payload) VALUES('33333333-3333-4333-8333-333333333333','tasks',1,gen_random_uuid(),'{"names":["existing mobile"],"done":[]}');
