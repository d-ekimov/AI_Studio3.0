-- DRAFT ONLY: no automatic migration or production execution. Tested only on synthetic CI.
-- Preflight under owner-approved maintenance: confirm current policies, triggers, user grants,
-- review count of pre-existing inconsistencies (do not delete or silently rewrite them).
begin;
-- Restrictive policies compose with existing permissive policies and do not widen access.
create policy ai_tasks_sync_project_owner_insert on public.ai_tasks
  as restrictive for insert to authenticated
  with check (project_id is null or exists(select 1 from public.ai_projects p
    where p.id=ai_tasks.project_id and p.user_id=(select auth.uid())));
create policy ai_tasks_sync_project_owner_update on public.ai_tasks
  as restrictive for update to authenticated using (true)
  with check (project_id is null or exists(select 1 from public.ai_projects p
    where p.id=ai_tasks.project_id and p.user_id=(select auth.uid())));

-- Immutable import receipt, no copy of message contents, no global import identity.
-- Deliberately no FK to target: a user-deleted target must NOT be resurrected on replay.
create table public.ai_sync_import_map (
  user_id uuid not null references auth.users(id) on delete cascade,
  source_namespace uuid not null,
  entity_kind text not null check(entity_kind in ('chat','message')),
  local_id text not null check(local_id ~ '^[A-Za-z0-9._:-]{1,128}$'),
  target_id uuid not null,
  created_at timestamptz not null default now(),
  primary key(user_id,source_namespace,entity_kind,local_id),
  unique(entity_kind,target_id)
);
alter table public.ai_sync_import_map enable row level security;
revoke all on public.ai_sync_import_map from public,anon,authenticated;
grant select,insert on public.ai_sync_import_map to authenticated;
create policy ai_sync_map_read on public.ai_sync_import_map for select to authenticated
  using(user_id=(select auth.uid()));
create policy ai_sync_map_insert on public.ai_sync_import_map for insert to authenticated
  with check(user_id=(select auth.uid()) and
    ((entity_kind='chat' and exists(select 1 from public.ai_chats c where c.id=target_id and c.user_id=(select auth.uid())))
     or (entity_kind='message' and exists(select 1 from public.ai_messages m join public.ai_chats c on c.id=m.chat_id
        where m.id=target_id and c.user_id=(select auth.uid())))));

-- Writes only within caller's own existing RLS privileges. No elevated role, no provider call,
-- no deletion, no overwrite. New stable models beyond the three legacy aliases are deliberately
-- unsupported until additive catalog/history compatibility and web UI are approved.
create function public.ai_sync_import_v1(p_namespace uuid,p_kind text,p_local_id text,
  p_payload jsonb,p_confirmed boolean,p_temporary boolean)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  u uuid := auth.uid();
  target uuid;
  parent_target uuid;
  parent_local text;
  title_value text;
  model_value text;
  role_value text;
  content_value text;
begin
  if u is null then raise exception 'authentication required' using errcode='42501';end if;
  if p_confirmed is distinct from true then return jsonb_build_object('status','consent_required');end if;
  if p_temporary is distinct from false then return jsonb_build_object('status','temporary_excluded');end if;
  if p_namespace is null or p_local_id is null or p_local_id !~ '^[A-Za-z0-9._:-]{1,128}$'
    or p_kind is null or p_kind not in ('chat','message')
    or jsonb_typeof(p_payload) is distinct from 'object' then
    return jsonb_build_object('status','invalid');
  end if;
  if p_kind='chat' then
    if not (p_payload ?& array['title','model'])
      or (p_payload - array['title','model']) <> '{}'::jsonb
      or jsonb_typeof(p_payload->'title') is distinct from 'string'
      or jsonb_typeof(p_payload->'model') is distinct from 'string' then
      return jsonb_build_object('status','invalid');
    end if;
    title_value := p_payload->>'title';
    if length(title_value)>200 or length(btrim(title_value))=0 then return jsonb_build_object('status','invalid');end if;
    model_value := case p_payload->>'model'
      when 'chatgpt' then 'chatgpt' when 'gpt-6-sol' then 'chatgpt' when 'GPT-6 Sol' then 'chatgpt'
      when 'deepseek' then 'deepseek' when 'deepseek-v4-1-flash' then 'deepseek' when 'DeepSeek' then 'deepseek'
      when 'gemini' then 'gemini' when 'gemini-3-7-flash' then 'gemini' when 'Gemini' then 'gemini'
      else null end;
    if model_value is null then return jsonb_build_object('status','unsupported_model');end if;
  else
    if not (p_payload ?& array['chat_local_id','role','content'])
      or (p_payload - array['chat_local_id','role','content']) <> '{}'::jsonb
      or jsonb_typeof(p_payload->'chat_local_id') is distinct from 'string'
      or jsonb_typeof(p_payload->'role') is distinct from 'string'
      or jsonb_typeof(p_payload->'content') is distinct from 'string' then
      return jsonb_build_object('status','invalid');
    end if;
    parent_local := p_payload->>'chat_local_id';
    role_value := p_payload->>'role';
    content_value := p_payload->>'content';
    if parent_local !~ '^[A-Za-z0-9._:-]{1,128}$' or role_value not in ('user','assistant')
      or length(content_value)>100000 or length(btrim(content_value))=0 then return jsonb_build_object('status','invalid');end if;
    select m.target_id into parent_target from public.ai_sync_import_map m
      where m.user_id=u and m.source_namespace=p_namespace and m.entity_kind='chat' and m.local_id=parent_local;
    if not found then return jsonb_build_object('status','parent_missing');end if;
    -- The own parent row lock also prevents deletion during insert. Do not recover a deleted chat.
    perform 1 from public.ai_chats c where c.id=parent_target and c.user_id=u for key share;
    if not found then return jsonb_build_object('status','conflict');end if;
  end if;
  -- Serializes replay of same identity; hash collisions merely serialize unrelated identities.
  perform pg_advisory_xact_lock(hashtextextended(u::text||':'||p_namespace::text||':'||p_kind||':'||p_local_id,0));
  select m.target_id into target from public.ai_sync_import_map m
      where m.user_id=u and m.source_namespace=p_namespace and m.entity_kind=p_kind and m.local_id=p_local_id;
  if found then
    if p_kind='chat' then
      perform 1 from public.ai_chats c where c.id=target and c.user_id=u
          and c.title=title_value and c.model=model_value for share;
    else
      perform 1 from public.ai_messages m join public.ai_chats c on c.id=m.chat_id
        where m.id=target and m.chat_id=parent_target and c.user_id=u
          and m.role=role_value and m.content=content_value and m.attachments='[]'::jsonb
          and m.research_job_id is null and m.citations='[]'::jsonb for share of m;
    end if;
    if found then return jsonb_build_object('status','replayed','id',target);end if;
    -- Modified, deleted, moved, or otherwise different remote record: preserve everything.
    return jsonb_build_object('status','conflict');
  end if;
  if p_kind='chat' then
    insert into public.ai_chats(user_id,title,model) values(u,title_value,model_value) returning id into target;
  else
    insert into public.ai_messages(chat_id,role,content) values(parent_target,role_value,content_value) returning id into target;
  end if;
  insert into public.ai_sync_import_map(user_id,source_namespace,entity_kind,local_id,target_id)
    values(u,p_namespace,p_kind,p_local_id,target);
  return jsonb_build_object('status','created','id',target);
end $$;
revoke all on function public.ai_sync_import_v1(uuid,text,text,jsonb,boolean,boolean) from public,anon,authenticated;
grant execute on function public.ai_sync_import_v1(uuid,text,text,jsonb,boolean,boolean) to authenticated;

-- Bound app RPCs: the expected session account is immutable across asynchronous requests.
-- Every function uses caller privileges and fails closed if the token belongs to another account.
create function public.ai_sync_capabilities_v1(p_expected_user uuid)
returns jsonb language sql stable security invoker set search_path='' as $$
 select case when auth.uid() is not null and auth.uid()=p_expected_user
 then jsonb_build_object('version',1,'plain_chat_import',true,'plain_chat_restore',true)
 else jsonb_build_object('version',1,'plain_chat_import',false,'plain_chat_restore',false) end
$$;
create function public.ai_sync_import_bound_v1(p_expected_user uuid,p_namespace uuid,p_kind text,p_local_id text,
 p_payload jsonb,p_confirmed boolean,p_temporary boolean)
returns jsonb language plpgsql security invoker set search_path='' as $$
begin
 if auth.uid() is null or auth.uid() is distinct from p_expected_user then raise exception 'account changed' using errcode='42501';end if;
 return public.ai_sync_import_v1(p_namespace,p_kind,p_local_id,p_payload,p_confirmed,p_temporary);
end $$;
create function public.ai_sync_list_v1(p_expected_user uuid,p_after uuid default null)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
begin
 if auth.uid() is null or auth.uid() is distinct from p_expected_user then raise exception 'account changed' using errcode='42501';end if;
 return (select coalesce(jsonb_agg(to_jsonb(c) order by c.id),'[]'::jsonb) from (
 select id,title,model,created_at,updated_at from public.ai_chats
 where user_id=p_expected_user and (p_after is null or id>p_after) order by id limit 50
 ) c);
end $$;
-- Restore one complete plain-text conversation only. No silent loss of linked research or attachments;
-- the legacy app format cannot represent these records safely. Bound total text and rows.
create function public.ai_sync_restore_chat_v1(p_expected_user uuid,p_chat uuid)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare c public.ai_chats%rowtype; n bigint; chars bigint; messages jsonb; roles jsonb; unsupported boolean; source_ids jsonb;
begin
 if auth.uid() is null or auth.uid() is distinct from p_expected_user then raise exception 'account changed' using errcode='42501';end if;
 select * into c from public.ai_chats where id=p_chat and user_id=p_expected_user;
 if not found then return jsonb_build_object('status','not_found');end if;
 if c.model not in ('chatgpt','deepseek','gemini') or length(c.title)>200 then return jsonb_build_object('status','unsupported_model');end if;
 select count(*),coalesce(sum(octet_length(content)),0),
 coalesce(bool_or(attachments<>'[]'::jsonb or citations<>'[]'::jsonb or research_job_id is not null or length(content)>100000 or length(btrim(content))=0 or role not in ('user','assistant')),false)
 into n,chars,unsupported from public.ai_messages where chat_id=p_chat;
 if n>500 or chars>1000000 then return jsonb_build_object('status','restore_limit');end if;
 if n=0 or unsupported then return jsonb_build_object('status','unsupported_content');end if;
 select jsonb_agg(content order by created_at,id),jsonb_agg(role order by created_at,id) into messages,roles from public.ai_messages where chat_id=p_chat;
 select coalesce(jsonb_agg(local_id),'[]'::jsonb) into source_ids from public.ai_sync_import_map
 where user_id=p_expected_user and entity_kind='chat' and target_id=p_chat;
 return jsonb_build_object('status','ready','id',c.id,'title',c.title,'model',c.model,'messages',messages,'roles',roles,'source_ids',source_ids);
end $$;
revoke all on function public.ai_sync_capabilities_v1(uuid), public.ai_sync_import_bound_v1(uuid,uuid,text,text,jsonb,boolean,boolean), public.ai_sync_list_v1(uuid,uuid),public.ai_sync_restore_chat_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.ai_sync_capabilities_v1(uuid), public.ai_sync_import_bound_v1(uuid,uuid,text,text,jsonb,boolean,boolean), public.ai_sync_list_v1(uuid,uuid),public.ai_sync_restore_chat_v1(uuid,uuid) to authenticated;

commit;
-- For rollback after real imports (future approved phase), disable RPC execution, keep maps/content,
-- and review data and compatibility before any destructive cleanup. No automatic down script.
