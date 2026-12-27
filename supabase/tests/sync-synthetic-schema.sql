-- Synthetic only; mirrors relevant live column metadata/policy shape, not database export.
-- No service credentials or actual users. Never run on hosted RAVDIC.
do $$ begin if current_database() <> 'sync_fixture' then raise exception 'fixture only';end if;end $$;
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema auth;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
grant usage on schema auth to authenticated,anon,service_role;
grant execute on function auth.uid() to authenticated,anon,service_role;
create table public.ai_chats(id uuid primary key default gen_random_uuid(),user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,title text not null default 'Новый чат',model text not null default 'chatgpt',created_at timestamptz not null default now(),updated_at timestamptz not null default now());
create table public.ai_messages(id uuid primary key default gen_random_uuid(),chat_id uuid not null references public.ai_chats(id) on delete cascade,role text not null check(role in ('user','assistant')),content text not null,created_at timestamptz not null default now(),attachments jsonb not null default '[]');
create table public.multi_ai_chats(id uuid primary key default gen_random_uuid(),user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,title text not null default 'Новый диалог',selected_models text[] not null default array['chatgpt','deepseek'],sequential_mode boolean not null default true,created_at timestamptz not null default now(),updated_at timestamptz not null default now());
create table public.multi_ai_messages(id uuid primary key default gen_random_uuid(),chat_id uuid not null references public.multi_ai_chats(id) on delete cascade,role text not null check(role in ('user','assistant')),model_key text check(model_key is null or model_key in ('chatgpt','deepseek','gemini')),speaker text not null,content text not null,created_at timestamptz not null default now(),attachments jsonb not null default '[]');
create table public.ai_projects(id uuid primary key default gen_random_uuid(),user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,name text not null,description text not null default '',state text not null default 'В работе',icon text not null default '✧',color text not null default 'purple-bg',created_at timestamptz not null default now(),updated_at timestamptz not null default now());
create table public.ai_tasks(id uuid primary key default gen_random_uuid(),user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,project_id uuid references public.ai_projects(id) on delete set null,title text not null,description text not null default '',done boolean not null default false,tag text not null default 'Новая',created_at timestamptz not null default now(),updated_at timestamptz not null default now());
alter table public.ai_chats enable row level security;
alter table public.ai_messages enable row level security;
alter table public.multi_ai_chats enable row level security;
alter table public.multi_ai_messages enable row level security;
alter table public.ai_projects enable row level security;
alter table public.ai_tasks enable row level security;
grant select,insert,update,delete on public.ai_chats,public.ai_messages,public.multi_ai_chats,public.multi_ai_messages,public.ai_projects,public.ai_tasks to authenticated;
create policy own_chat on public.ai_chats for all to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
create policy own_message on public.ai_messages for all to authenticated using(exists(select 1 from public.ai_chats c where c.id=chat_id and c.user_id=(select auth.uid()))) with check(exists(select 1 from public.ai_chats c where c.id=chat_id and c.user_id=(select auth.uid())));
create policy own_multi on public.multi_ai_chats for all to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
create policy own_multi_message on public.multi_ai_messages for all to authenticated using(exists(select 1 from public.multi_ai_chats c where c.id=chat_id and c.user_id=auth.uid())) with check(exists(select 1 from public.multi_ai_chats c where c.id=chat_id and c.user_id=auth.uid()));
create policy own_project on public.ai_projects for all to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
create policy own_task on public.ai_tasks for all to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
-- The actual repo research migration will be applied verbatim next, including existing guards.
insert into auth.users values ('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
insert into public.ai_projects(id,user_id,name) values
 ('11111111-1111-4111-8111-111111111112','11111111-1111-4111-8111-111111111111','synthetic A'),
 ('22222222-2222-4222-8222-222222222223','22222222-2222-4222-8222-222222222222','synthetic B');
insert into public.ai_chats(id,user_id,title) values
 ('11111111-1111-4111-8111-111111111113','11111111-1111-4111-8111-111111111111','synthetic legacy A'),
 ('22222222-2222-4222-8222-222222222224','22222222-2222-4222-8222-222222222222','synthetic legacy B');
insert into public.multi_ai_chats(id,user_id,title) values
 ('11111111-1111-4111-8111-111111111114','11111111-1111-4111-8111-111111111111','synthetic multi A'),
 ('22222222-2222-4222-8222-222222222225','22222222-2222-4222-8222-222222222222','synthetic multi B');
