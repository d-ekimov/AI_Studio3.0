begin;
drop function public.multi_list_chats(uuid);
create function public.multi_list_chats(p_user uuid)
returns table(chat_id uuid,branch_id uuid,updated_at timestamptz,title text,participants jsonb,history_mode text,share_previous boolean,round_id uuid,round_status text)
language sql stable set search_path='' as $$
 select b.chat_id,b.id,r.updated_at,left(r.plan->>'prompt',120),r.plan->'participants',coalesce(r.plan->>'historyMode','standard'),coalesce((r.plan->>'sharePreviousRounds')::boolean,true),r.id,r.status
 from public.multi_memory_branches b
 join lateral (select x.id,x.updated_at,x.plan,x.status from public.multi_rounds x where x.branch_id=b.id and x.user_id=p_user order by x.updated_at desc limit 1) r on true
 where b.user_id=p_user order by r.updated_at desc limit 100;
$$;
revoke all on function public.multi_list_chats(uuid) from public,anon,authenticated;
grant execute on function public.multi_list_chats(uuid) to service_role;
commit;
