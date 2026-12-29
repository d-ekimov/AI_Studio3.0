\set ON_ERROR_STOP on
-- Disposable loopback-only rehearsal. Base relations are synthetic; apply actual
-- candidate SQL with real Supabase Auth/PostgREST and independent login sessions.
CREATE TABLE public.ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),title text NOT NULL,model text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.ai_messages(id uuid PRIMARY KEY,chat_id uuid NOT NULL REFERENCES public.ai_chats(id) ON DELETE CASCADE,role text NOT NULL,content text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),attachments jsonb NOT NULL DEFAULT '[]',research_job_id uuid,citations jsonb NOT NULL DEFAULT '[]');
CREATE TABLE public.ai_mobile_chat_records(user_id uuid REFERENCES auth.users(id),id text,revision bigint NOT NULL,deleted boolean NOT NULL DEFAULT false,deleting boolean NOT NULL DEFAULT false,payload jsonb,updated_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(user_id,id));
CREATE TABLE public.research_jobs(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),chat_id uuid,multi_chat_id uuid,status text NOT NULL);
ALTER TABLE public.ai_chats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_messages ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ai_chats,public.ai_messages,public.ai_mobile_chat_records TO authenticated,service_role;
CREATE POLICY fixture_chat_owner ON public.ai_chats FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY fixture_message_owner ON public.ai_messages FOR ALL TO authenticated USING(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid())) WITH CHECK(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid()));
CREATE TABLE public.ai_projects(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,name text NOT NULL,description text NOT NULL DEFAULT '',state text NOT NULL DEFAULT 'В работе',icon text NOT NULL DEFAULT '✧',color text NOT NULL DEFAULT 'purple-bg',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.ai_tasks(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,project_id uuid REFERENCES public.ai_projects(id) ON DELETE SET NULL,title text NOT NULL,description text NOT NULL DEFAULT '',done boolean NOT NULL DEFAULT false,tag text NOT NULL DEFAULT 'Новая',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.ai_projects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_tasks ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ai_projects,public.ai_tasks TO authenticated,service_role;
CREATE POLICY fixture_project_owner ON public.ai_projects FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY fixture_task_owner ON public.ai_tasks FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid() AND (project_id IS NULL OR EXISTS(SELECT 1 FROM public.ai_projects p WHERE p.id=project_id AND p.user_id=auth.uid())));

-- Local counterpart of the existing legacy reader gate, not a production source
-- copy. Verify actual signed JWT, active real auth session, account and MFA.
CREATE SCHEMA ravdic_legacy_envelope_private;
CREATE TABLE ravdic_legacy_envelope_private.control(singleton boolean PRIMARY KEY,mode text NOT NULL);
INSERT INTO ravdic_legacy_envelope_private.control VALUES(true,'disabled');
CREATE TABLE ravdic_legacy_envelope_private.pilot_accounts(user_id uuid PRIMARY KEY REFERENCES auth.users(id));
CREATE FUNCTION ravdic_legacy_envelope_private.assert_owner(p_expected uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE sid uuid;claims jsonb;BEGIN
 claims:=auth.jwt();sid:=nullif(claims->>'session_id','')::uuid;
 IF p_expected IS NULL OR auth.uid() IS DISTINCT FROM p_expected OR claims->>'role' IS DISTINCT FROM 'authenticated' OR claims->>'client_id' IS NOT NULL OR sid IS NULL OR NOT EXISTS(SELECT 1 FROM ravdic_legacy_envelope_private.control WHERE singleton AND mode='pilot') OR NOT EXISTS(SELECT 1 FROM ravdic_legacy_envelope_private.pilot_accounts WHERE user_id=p_expected) OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=p_expected AND u.deleted_at IS NULL AND NOT u.is_anonymous AND (u.banned_until IS NULL OR u.banned_until<=statement_timestamp()) AND u.email_confirmed_at IS NOT NULL) OR NOT EXISTS(SELECT 1 FROM auth.sessions s WHERE s.id=sid AND s.user_id=p_expected AND s.oauth_client_id IS NULL AND (s.not_after IS NULL OR s.not_after>statement_timestamp()) AND (NOT EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=p_expected AND f.status::text='verified') OR (s.aal::text='aal2' AND claims->>'aal'='aal2'))) THEN RAISE EXCEPTION 'fixture owner access denied' USING ERRCODE='42501';END IF;
 RETURN p_expected;
END $f$;
REVOKE ALL ON SCHEMA ravdic_legacy_envelope_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ravdic_legacy_envelope_private.assert_owner(uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ai_mobile_chat_cloud_authorized_v1(p_expected_user uuid) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN RETURN ravdic_legacy_envelope_private.assert_owner(p_expected_user)=p_expected_user;EXCEPTION WHEN insufficient_privilege THEN RETURN false;END $f$;
\ir ../../supabase/drafts/ai-mobile-workspace-primary-v1.sql
\ir ../../supabase/drafts/ai-mobile-workspace-templates-v1.sql
\ir shared-route-fence-candidate.sql
-- Local CLI's postgres is CREATEROLE, not superuser. Grant only the fixture installer role the ability to assign owned functions.
GRANT ravdic_shared_writer TO postgres WITH SET TRUE;
\ir shared-canonical-metadata-candidate.sql
\i /tmp/ravdic-local-real-text-turn.sql
\ir canonical-workspace-v2-candidate.sql
\i /tmp/ravdic-workspace-read-write-v2-fixture.sql
\ir canonical-workspace-import-v2-candidate.sql
\ir canonical-workspace-receipt-v2-candidate.sql
NOTIFY pgrst,'reload schema';

CREATE TABLE public.multi_ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),title text NOT NULL,selected_models text[] NOT NULL,sequential_mode boolean NOT NULL,created_at timestamptz NOT NULL,updated_at timestamptz NOT NULL);
CREATE TABLE public.multi_ai_messages(id uuid PRIMARY KEY,chat_id uuid NOT NULL REFERENCES public.multi_ai_chats(id) ON DELETE CASCADE,role text NOT NULL,model_key text,speaker text NOT NULL,content text NOT NULL,created_at timestamptz NOT NULL,attachments jsonb NOT NULL DEFAULT '[]',research_job_id uuid REFERENCES public.research_jobs(id),citations jsonb NOT NULL DEFAULT '[]');
CREATE TABLE public.multi_memory_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),created_at timestamptz NOT NULL DEFAULT now(),title text,pinned boolean NOT NULL DEFAULT false,UNIQUE(id,user_id));
CREATE TABLE public.multi_memory_branches(id uuid PRIMARY KEY,chat_id uuid NOT NULL,user_id uuid NOT NULL,FOREIGN KEY(chat_id,user_id) REFERENCES public.multi_memory_chats(id,user_id) ON DELETE CASCADE,UNIQUE(id,chat_id,user_id));
CREATE TABLE public.multi_memory_messages(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),branch_id uuid NOT NULL,chat_id uuid NOT NULL,user_id uuid NOT NULL,sequence_no bigint NOT NULL,role text NOT NULL,participant_id text,content text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),round_id uuid,speaker text,avatar text,FOREIGN KEY(branch_id,chat_id,user_id) REFERENCES public.multi_memory_branches(id,chat_id,user_id) ON DELETE CASCADE,UNIQUE(branch_id,sequence_no));
CREATE TABLE public.multi_rounds(id uuid PRIMARY KEY,user_id uuid NOT NULL,chat_id uuid NOT NULL REFERENCES public.multi_memory_chats(id) ON DELETE CASCADE,branch_id uuid NOT NULL REFERENCES public.multi_memory_branches(id) ON DELETE CASCADE,plan jsonb NOT NULL,status text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT,INSERT,UPDATE,DELETE ON public.multi_ai_chats,public.multi_ai_messages TO authenticated;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.multi_memory_chats,public.multi_memory_branches,public.multi_memory_messages,public.multi_rounds TO service_role;
ALTER TABLE public.multi_ai_chats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.multi_ai_messages ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_old_chat ON public.multi_ai_chats FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY fixture_old_message ON public.multi_ai_messages FOR ALL TO authenticated USING(EXISTS(SELECT 1 FROM public.multi_ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid())) WITH CHECK(EXISTS(SELECT 1 FROM public.multi_ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid()));
ALTER TABLE public.research_jobs ADD FOREIGN KEY(multi_chat_id) REFERENCES public.multi_ai_chats(id) ON DELETE CASCADE;
ALTER TABLE public.multi_rounds ADD COLUMN previous jsonb NOT NULL DEFAULT '[]',ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),ADD COLUMN attempt_id uuid,ADD COLUMN step_cursor integer,ADD COLUMN steps jsonb,ADD COLUMN replies jsonb NOT NULL DEFAULT '[]',ADD COLUMN reason text,ADD COLUMN stop_requested boolean NOT NULL DEFAULT false,ALTER COLUMN status SET DEFAULT 'ready';
ALTER TABLE public.research_jobs ADD FOREIGN KEY(chat_id) REFERENCES public.ai_chats(id) ON DELETE CASCADE;
ALTER TABLE public.ai_messages ADD FOREIGN KEY(research_job_id) REFERENCES public.research_jobs(id);
CREATE TABLE public.research_calls(id uuid PRIMARY KEY,job_id uuid REFERENCES public.research_jobs(id) ON DELETE SET NULL,user_id uuid NOT NULL,step_key text NOT NULL,result jsonb,usage jsonb,actual numeric,status text NOT NULL);
CREATE TABLE public.research_sources(id uuid PRIMARY KEY,job_id uuid NOT NULL REFERENCES public.research_jobs(id) ON DELETE CASCADE);
CREATE TABLE public.research_events(id uuid PRIMARY KEY,job_id uuid NOT NULL REFERENCES public.research_jobs(id) ON DELETE CASCADE);
ALTER TABLE public.research_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.research_calls ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.research_calls TO service_role;
\i /tmp/ravdic-project-copy-real-delete.sql
\ir shared-rich-context-candidate.sql
\ir shared-upload-ticket-candidate.sql
\ir project-file-registry-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_prepare_v1(uuid,uuid,uuid,uuid,bigint,text,text,bigint,boolean),public.ai_shared_project_file_commit_v1(uuid,uuid,uuid,bigint,uuid,boolean),public.ai_shared_project_files_read_v1(uuid,uuid),public.ai_shared_project_file_delete_prepare_v1(uuid,uuid,uuid,bigint,uuid,boolean),public.ai_shared_project_files_capability_v1(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_claim_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_shared_project_file_verify_v1(uuid,uuid,text,uuid,uuid,uuid,text,text),public.ai_shared_project_file_cleanup_claim_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_shared_project_file_cleanup_finish_v1(uuid,uuid,text,uuid,uuid,boolean),public.ai_shared_project_file_read_binding_v1(uuid,uuid,text,uuid,uuid),public.ai_shared_project_file_fail_claim_v1(uuid,uuid,text,uuid,uuid,boolean,boolean,uuid,text),public.ai_shared_project_file_cleanup_status_v1(uuid,uuid,text,uuid,uuid,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_observe_upload_v1(uuid,uuid,text,uuid,uuid) TO service_role;
CREATE POLICY fixture_project_storage_legacy_permissive ON storage.objects FOR ALL TO authenticated USING(bucket_id='chat-attachments') WITH CHECK(bucket_id='chat-attachments');
NOTIFY pgrst,'reload schema';

\ir project-file-copy-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_manifest_v1(uuid,uuid,bigint,uuid[],boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_copy_binding_v1(uuid,uuid,text,uuid,uuid,bigint) TO service_role;
NOTIFY pgrst,'reload schema';

\ir shared-multi-bridge-candidate.sql
\ir shared-multi-bridge-read-candidate.sql
\ir shared-native-multi-attachment-proof-candidate.sql
\ir shared-native-multi-upload-ticket-candidate.sql
\i /tmp/ravdic-project-paired-native-init-step.sql
\i /tmp/ravdic-native-create-fixture.sql
REVOKE ALL ON FUNCTION public.multi_041_create(uuid,uuid,uuid,uuid,jsonb),public.multi_041_init(uuid,uuid),public.multi_041_step(uuid,uuid,text,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.multi_041_create(uuid,uuid,uuid,uuid,jsonb),public.multi_041_init(uuid,uuid),public.multi_041_step(uuid,uuid,text,uuid,jsonb) TO service_role;
\ir shared-native-multi-attachment-bind-candidate.sql
\i /tmp/ravdic-native-delete-fixture.sql
\ir shared-native-multi-attachment-cleanup-candidate.sql
\ir shared-native-multi-rich-history-candidate.sql
\i /tmp/ravdic-native-rich-create-fixture.sql
\ir project-file-copy-intent-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_copy_capability_v1(uuid),public.ai_shared_project_file_manifest_v1(uuid,uuid,bigint,uuid[],boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_copy_reserve_v1(uuid,uuid,text,text,uuid,uuid,uuid,uuid,bigint,boolean),public.ai_shared_project_file_copy_inspect_v1(uuid,uuid,text,text,uuid,uuid),public.ai_shared_project_file_copy_claim_v1(uuid,uuid,text,text,uuid,uuid),public.ai_shared_project_file_copy_ack_v1(uuid,uuid,text,text,uuid,uuid,uuid,text,text) TO service_role;
NOTIFY pgrst,'reload schema';
