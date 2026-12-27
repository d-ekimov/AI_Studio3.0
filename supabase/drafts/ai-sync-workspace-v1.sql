
-- DRAFT ONLY. Account-private mobile workspace recovery; does not change legacy web projects/tasks.
begin;
create table public.ai_sync_workspace_snapshots(
 user_id uuid not null references auth.users(id) on delete cascade,
 id uuid not null,
 kind text not null check(kind in ('projects','tasks')),
 payload jsonb not null,
 created_at timestamptz not null default now(),
 primary key(user_id,id),
 check((kind='projects' and jsonb_typeof(payload)='array') or (kind='tasks' and jsonb_typeof(payload)='object')),
 check(octet_length(payload::text)<=1000000)
);
alter table public.ai_sync_workspace_snapshots enable row level security;
revoke all on public.ai_sync_workspace_snapshots from public,anon,authenticated;
grant select on public.ai_sync_workspace_snapshots to authenticated;
grant insert(user_id,id,kind,payload) on public.ai_sync_workspace_snapshots to authenticated;
create policy ai_sync_workspace_read on public.ai_sync_workspace_snapshots for select to authenticated using(user_id=(select auth.uid()));
create policy ai_sync_workspace_insert on public.ai_sync_workspace_snapshots for insert to authenticated with check(user_id=(select auth.uid()));
create index ai_sync_workspace_list_idx on public.ai_sync_workspace_snapshots(user_id,kind,created_at desc,id);
-- Defend direct INSERT too. Limit immutable versions; do not silently purge old backup.
create function public.ai_sync_workspace_capacity_guard() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if auth.uid() is null or new.user_id is distinct from auth.uid() then raise exception 'account changed' using errcode='42501';end if;
 perform pg_advisory_xact_lock(hashtextextended(new.user_id::text||':'||new.kind,0));
 if (select count(*) from public.ai_sync_workspace_snapshots where user_id=new.user_id and kind=new.kind)>=50 then
  raise exception 'snapshot capacity' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function public.ai_sync_workspace_capacity_guard() from public,anon,authenticated;
create trigger ai_sync_workspace_capacity before insert on public.ai_sync_workspace_snapshots for each row execute function public.ai_sync_workspace_capacity_guard();
create function public.ai_sync_workspace_list_v1(p_expected_user uuid,p_kind text)
 returns jsonb language plpgsql stable security invoker set search_path='' as $$
begin
 if auth.uid() is null or auth.uid() is distinct from p_expected_user then raise exception 'account changed' using errcode='42501';end if;
 if p_kind not in ('projects','tasks') or p_kind is null then raise exception 'invalid kind' using errcode='22023';end if;
 return (select coalesce(jsonb_agg(to_jsonb(s) order by s.created_at desc,s.id),'[]'::jsonb) from (
 select id,created_at from public.ai_sync_workspace_snapshots where user_id=p_expected_user and kind=p_kind order by created_at desc,id limit 50) s);
end $$;
create function public.ai_sync_workspace_get_v1(p_expected_user uuid,p_id uuid,p_kind text)
 returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare value jsonb;
begin
 if auth.uid() is null or auth.uid() is distinct from p_expected_user then raise exception 'account changed' using errcode='42501';end if;
 select payload into value from public.ai_sync_workspace_snapshots where user_id=p_expected_user and id=p_id and kind=p_kind;
 if not found then return jsonb_build_object('status','not_found');end if;
 return jsonb_build_object('status','ready','kind',p_kind,'id',p_id,'payload',value);
end $$;
create function public.ai_sync_workspace_write_v1(p_expected_user uuid,p_id uuid,p_kind text,p_payload jsonb,p_confirmed boolean)
 returns jsonb language plpgsql security invoker set search_path='' as $$
declare existing public.ai_sync_workspace_snapshots%rowtype;
begin
 if auth.uid() is null or auth.uid() is distinct from p_expected_user then raise exception 'account changed' using errcode='42501';end if;
 if p_confirmed is distinct from true then return jsonb_build_object('status','consent_required');end if;
 if p_id is null or p_kind is null or p_kind not in ('projects','tasks') or p_payload is null or octet_length(p_payload::text)>1000000
  or (p_kind='projects' and jsonb_typeof(p_payload)<>'array') or (p_kind='tasks' and jsonb_typeof(p_payload)<>'object')
 then return jsonb_build_object('status','invalid');end if;
 perform pg_advisory_xact_lock(hashtextextended(p_expected_user::text||':'||p_kind,0));
 select * into existing from public.ai_sync_workspace_snapshots where user_id=p_expected_user and id=p_id;
 if found then
  if existing.kind=p_kind and existing.payload=p_payload then return jsonb_build_object('status','replayed','id',p_id);end if;
  return jsonb_build_object('status','conflict');
 end if;
 if (select count(*) from public.ai_sync_workspace_snapshots where user_id=p_expected_user and kind=p_kind)>=50 then return jsonb_build_object('status','capacity');end if;
 insert into public.ai_sync_workspace_snapshots(user_id,id,kind,payload) values(p_expected_user,p_id,p_kind,p_payload);
 return jsonb_build_object('status','created','id',p_id);
end $$;
revoke all on function public.ai_sync_workspace_list_v1(uuid,text),public.ai_sync_workspace_get_v1(uuid,uuid,text),public.ai_sync_workspace_write_v1(uuid,uuid,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.ai_sync_workspace_list_v1(uuid,text),public.ai_sync_workspace_get_v1(uuid,uuid,text),public.ai_sync_workspace_write_v1(uuid,uuid,text,jsonb,boolean) to authenticated;
commit;
