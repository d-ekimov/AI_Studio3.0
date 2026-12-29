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

-- Extend disposable table shape for the existing repository's actual research routines.
ALTER TABLE public.research_jobs ALTER COLUMN id SET DEFAULT gen_random_uuid(),ALTER COLUMN status SET DEFAULT 'queued',ADD COLUMN request_id uuid NOT NULL DEFAULT gen_random_uuid(),ADD COLUMN query text NOT NULL DEFAULT 'fixture',ADD COLUMN mode text NOT NULL DEFAULT 'web',ADD COLUMN budget integer NOT NULL DEFAULT 2,ADD COLUMN spent integer NOT NULL DEFAULT 0,ADD COLUMN work jsonb NOT NULL DEFAULT '{}',ADD COLUMN phase text NOT NULL DEFAULT 'plan',ADD COLUMN analysis text,ADD COLUMN error text,ADD COLUMN lease_until timestamptz,ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),ADD UNIQUE(user_id,request_id);
ALTER TABLE public.research_calls ALTER COLUMN id SET DEFAULT gen_random_uuid(),ALTER COLUMN status SET DEFAULT 'requested',ADD COLUMN reserved integer NOT NULL DEFAULT 0,ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),ADD COLUMN finished_at timestamptz,ADD UNIQUE(job_id,step_key);
ALTER TABLE public.research_sources ALTER COLUMN id SET DEFAULT gen_random_uuid(),ADD COLUMN title text,ADD COLUMN content text,ADD COLUMN published_at text,ADD COLUMN fetched_at timestamptz;
ALTER TABLE public.research_events ALTER COLUMN id SET DEFAULT gen_random_uuid(),ADD COLUMN message text;
CREATE TABLE public.multi_ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL);
create function public.research_create(p_user uuid,p_chat uuid,p_kind text,p_request uuid,p_query text,p_mode text)
returns public.research_jobs language plpgsql security definer set search_path='' as $$
declare j public.research_jobs; b integer;
begin
 if p_mode not in ('web','deep') or p_kind not in ('chat','multi') or length(trim(p_query)) not between 1 and 500 then raise exception 'Invalid research request';end if;
 if (p_kind='chat' and not exists(select 1 from public.ai_chats where id=p_chat and user_id=p_user)) or
    (p_kind='multi' and not exists(select 1 from public.multi_ai_chats where id=p_chat and user_id=p_user)) then raise exception 'Conversation not owned';end if;
 perform pg_advisory_xact_lock(hashtextextended('research_global_monthly_budget',0));
 select * into j from public.research_jobs where user_id=p_user and request_id=p_request;
 if found then
  if j.query<>trim(p_query) or j.mode<>p_mode or coalesce(j.chat_id,j.multi_chat_id)<>p_chat then raise exception 'Request ID already used';end if;
  return j;
 end if;
 b:=case when p_mode='deep' then 12 else 2 end;
 if (select coalesce(sum(reserved),0) from public.research_calls where step_key='reservation' and created_at>=date_trunc('month',now() at time zone 'UTC') at time zone 'UTC')+b>800 then raise exception 'Monthly search budget exhausted';end if;
 if (select count(*) from public.research_calls where step_key='reservation' and user_id=p_user and created_at>now()-interval '1 day')>=20 or
    (p_mode='deep' and (select count(*) from public.research_calls where step_key='reservation' and reserved=12 and user_id=p_user and created_at>now()-interval '1 day')>=3) then raise exception 'Daily research limit exhausted';end if;
 if exists(select 1 from public.research_jobs where user_id=p_user and status in ('queued','running')) then raise exception 'Another research is running';end if;
 insert into public.research_jobs(user_id,chat_id,multi_chat_id,request_id,query,mode,budget)
 values(p_user,case when p_kind='chat' then p_chat end,case when p_kind='multi' then p_chat end,p_request,trim(p_query),p_mode,b) returning * into j;
 insert into public.research_calls(job_id,user_id,step_key,reserved,status,finished_at)values(j.id,p_user,'reservation',b,'succeeded',now());
 insert into public.research_events(job_id,message)values(j.id,'Задача создана; поисковый бюджет зарезервирован.');return j;
end $$;
create function public.research_claim(p_job uuid default null) returns public.research_jobs
language plpgsql security definer set search_path='' as $$
declare j public.research_jobs;
begin
 select * into j from public.research_jobs where (p_job is null or id=p_job) and status in ('queued','running')
  and (lease_until is null or lease_until<now()) order by created_at for update skip locked limit 1;
 if not found then return null;end if;
 if exists(select 1 from public.research_calls where job_id=j.id and status='requested')then
  update public.research_jobs set status='unknown',error='Предыдущий платный шаг не завершился. Автоповтор отключён.',lease_until=null,updated_at=now() where id=j.id;
  update public.research_calls set status='unknown' where job_id=j.id and status='requested';return null;
 end if;
 update public.research_jobs set status='running',lease_until=now()+interval '120 seconds',updated_at=now() where id=j.id returning * into j;
 return j;
end $$;
create function public.research_begin_call(p_job uuid,p_step text,p_credits integer) returns uuid
language plpgsql security definer set search_path='' as $$
declare j public.research_jobs; result uuid;
begin
 select * into j from public.research_jobs where id=p_job for update;
 if not found or j.status<>'running' or j.lease_until<now() or p_credits not between 0 and 2 or j.spent+p_credits>j.budget then raise exception 'Research call denied or budget exhausted';end if;
 insert into public.research_calls(job_id,user_id,step_key,reserved)values(p_job,j.user_id,p_step,p_credits)returning id into result;
 update public.research_jobs set spent=spent+p_credits where id=p_job;return result;
end $$;
create function public.research_finish_step(p_job uuid,p_call uuid,p_work jsonb,p_phase text,p_message text,p_sources jsonb default '[]',p_analysis text default null,p_actual numeric default null)
returns void language plpgsql security definer set search_path='' as $$
declare j public.research_jobs;s jsonb;
begin
 select * into j from public.research_jobs where id=p_job for update;
 if not found or j.status<>'running' then raise exception 'Research is no longer running';end if;
 if p_call is not null then
  update public.research_calls set status='succeeded',finished_at=now(),actual=p_actual where id=p_call and job_id=p_job and status='requested';
  if not found then raise exception 'Call has already been settled';end if;
  if p_actual is not null and p_actual>(select reserved from public.research_calls where id=p_call) then
   update public.research_jobs set status='failed',error='Поисковый API превысил зарезервированную стоимость; новые вызовы остановлены.',lease_until=null where id=p_job;return;
  end if;
 end if;
 for s in select value from jsonb_array_elements(p_sources)loop
  insert into public.research_sources(job_id,label,url,title,content,published_at,fetched_at)
  values(p_job,s->>'label',s->>'url',s->>'title',s->>'content',s->>'published_at',(s->>'fetched_at')::timestamptz);
 end loop;
 update public.research_jobs set work=p_work,phase=p_phase,analysis=coalesce(p_analysis,analysis),
  status=case when p_phase='ready' then 'ready' else 'queued' end,lease_until=null,updated_at=now() where id=p_job;
 insert into public.research_events(job_id,message)values(p_job,left(p_message,500));
end $$;
create function public.research_answer_claim(p_job uuid,p_request uuid,p_model text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare j public.research_jobs;c public.research_calls;k text;
begin
 select * into j from public.research_jobs where id=p_job for update;
 if not found or j.status<>'ready' or p_model not in ('chatgpt','deepseek','gemini') then raise exception 'Materials not ready';end if;
 k:='answer:'||p_model||':'||p_request::text;
 select * into c from public.research_calls where job_id=p_job and step_key=k;
 if found then return to_jsonb(c)||jsonb_build_object('claimed',false);end if;
 if (select count(*) from public.research_calls where job_id=p_job and step_key like 'answer:%')>=5 then raise exception 'Answer limit exhausted';end if;
 insert into public.research_calls(job_id,user_id,step_key,reserved)values(p_job,j.user_id,k,0)returning * into c;
 return to_jsonb(c)||jsonb_build_object('claimed',true);
end $$;
REVOKE ALL ON FUNCTION public.research_create(uuid,uuid,text,uuid,text,text),public.research_claim(uuid),public.research_begin_call(uuid,text,integer),public.research_finish_step(uuid,uuid,jsonb,text,text,jsonb,text,numeric),public.research_answer_claim(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.research_create(uuid,uuid,text,uuid,text,text),public.research_claim(uuid),public.research_begin_call(uuid,text,integer),public.research_finish_step(uuid,uuid,jsonb,text,text,jsonb,text,numeric),public.research_answer_claim(uuid,uuid,text) TO service_role;

-- Actual observed old owner policy shape (ALL rather than previous read-only mock).
DROP POLICY fixture_old_message_owner ON public.ai_messages;
CREATE POLICY fixture_old_message_owner ON public.ai_messages FOR ALL TO authenticated USING(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid())) WITH CHECK(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid()));

ALTER TABLE storage.buckets ADD COLUMN file_size_limit bigint;
UPDATE storage.buckets SET file_size_limit=10485760 WHERE id='chat-attachments';
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $f$ SELECT jsonb_build_object('session_id',coalesce(nullif(current_setting('fixture.session',true),''),'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81')) $f$;

ALTER TABLE public.multi_ai_chats ADD COLUMN title text NOT NULL DEFAULT '',ADD COLUMN selected_models text[] NOT NULL DEFAULT ARRAY['chatgpt','deepseek'],ADD COLUMN sequential_mode boolean NOT NULL DEFAULT true,ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE public.multi_ai_messages ADD COLUMN chat_id uuid REFERENCES public.multi_ai_chats(id) ON DELETE CASCADE,ADD COLUMN role text NOT NULL DEFAULT 'user',ADD COLUMN model_key text,ADD COLUMN speaker text NOT NULL DEFAULT 'User',ADD COLUMN content text NOT NULL DEFAULT '',ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),ADD COLUMN attachments jsonb NOT NULL DEFAULT '[]',ADD COLUMN citations jsonb NOT NULL DEFAULT '[]';
INSERT INTO public.multi_ai_chats(id,user_id,title) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa4','11111111-1111-4111-8111-111111111111','legacy fixture'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb4','22222222-2222-4222-8222-222222222222','foreign');
ALTER TABLE public.research_jobs ADD CONSTRAINT research_jobs_check1 CHECK(num_nonnulls(chat_id,multi_chat_id)=1),ADD FOREIGN KEY(multi_chat_id) REFERENCES public.multi_ai_chats(id) ON DELETE CASCADE;
ALTER TABLE public.multi_ai_chats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.multi_ai_messages ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.multi_ai_chats,public.multi_ai_messages TO authenticated;
CREATE POLICY fixture_old_multi_chat ON public.multi_ai_chats FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY fixture_old_multi_message ON public.multi_ai_messages FOR ALL TO authenticated USING(EXISTS(SELECT 1 FROM public.multi_ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid())) WITH CHECK(EXISTS(SELECT 1 FROM public.multi_ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid()));
CREATE TABLE public.multi_memory_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),created_at timestamptz NOT NULL DEFAULT now(),title text,pinned boolean NOT NULL DEFAULT false,UNIQUE(id,user_id));
CREATE TABLE public.multi_memory_branches(id uuid PRIMARY KEY,chat_id uuid NOT NULL,user_id uuid NOT NULL,FOREIGN KEY(chat_id,user_id) REFERENCES public.multi_memory_chats(id,user_id) ON DELETE CASCADE,UNIQUE(id,chat_id,user_id));
CREATE TABLE public.multi_memory_messages(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),branch_id uuid NOT NULL,chat_id uuid NOT NULL,user_id uuid NOT NULL,sequence_no bigint NOT NULL,role text NOT NULL,participant_id text,content text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),round_id uuid,speaker text,avatar text,FOREIGN KEY(branch_id,chat_id,user_id) REFERENCES public.multi_memory_branches(id,chat_id,user_id) ON DELETE CASCADE,UNIQUE(branch_id,sequence_no));
CREATE TABLE public.multi_rounds(id uuid PRIMARY KEY,user_id uuid NOT NULL,chat_id uuid NOT NULL REFERENCES public.multi_memory_chats(id) ON DELETE CASCADE,branch_id uuid NOT NULL REFERENCES public.multi_memory_branches(id) ON DELETE CASCADE,plan jsonb NOT NULL,status text NOT NULL DEFAULT 'ready',updated_at timestamptz NOT NULL DEFAULT now());

ALTER TABLE public.multi_rounds ADD COLUMN attempt_id uuid,ADD COLUMN previous jsonb NOT NULL DEFAULT '[]',ADD COLUMN replies jsonb NOT NULL DEFAULT '[]',ADD COLUMN reason text;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.multi_memory_chats,public.multi_memory_branches,public.multi_memory_messages,public.multi_rounds TO service_role;
ALTER TABLE public.multi_memory_messages ADD UNIQUE(id,branch_id,chat_id,user_id);
CREATE TABLE public.multi_memory_records(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),branch_id uuid NOT NULL,chat_id uuid NOT NULL,user_id uuid NOT NULL,participant_id text,visibility text NOT NULL CHECK(visibility IN('shared','private')),content text NOT NULL CHECK(length(content) BETWEEN 1 AND 12000),pinned boolean NOT NULL DEFAULT false,active boolean NOT NULL DEFAULT true,created_at timestamptz NOT NULL DEFAULT now(),CHECK(visibility='shared' OR participant_id IS NOT NULL),FOREIGN KEY(branch_id,chat_id,user_id) REFERENCES public.multi_memory_branches(id,chat_id,user_id) ON DELETE CASCADE,UNIQUE(id,branch_id,chat_id,user_id));
CREATE TABLE public.multi_memory_sources(memory_id uuid NOT NULL,message_id uuid NOT NULL,branch_id uuid NOT NULL,chat_id uuid NOT NULL,user_id uuid NOT NULL,PRIMARY KEY(memory_id,message_id),FOREIGN KEY(memory_id,branch_id,chat_id,user_id) REFERENCES public.multi_memory_records(id,branch_id,chat_id,user_id) ON DELETE CASCADE,FOREIGN KEY(message_id,branch_id,chat_id,user_id) REFERENCES public.multi_memory_messages(id,branch_id,chat_id,user_id) ON DELETE CASCADE);
ALTER TABLE public.multi_memory_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.multi_memory_sources ENABLE ROW LEVEL SECURITY;

GRANT SELECT,INSERT,UPDATE,DELETE ON public.multi_memory_records,public.multi_memory_sources TO service_role;
\ir ../../supabase/drafts/041_multi_stabilization.sql
