begin;
create function public.multi_list_chats(p_user uuid)
returns table(chat_id uuid,branch_id uuid,updated_at timestamptz,title text)
language sql stable set search_path='' as $$
 select b.chat_id,b.id,r.updated_at,left(r.plan->>'prompt',120)
 from public.multi_memory_branches b
 join lateral (select x.updated_at,x.plan from public.multi_rounds x where x.branch_id=b.id and x.user_id=p_user order by x.updated_at desc limit 1) r on true
 where b.user_id=p_user order by r.updated_at desc limit 100;
$$;
create function public.multi_restore_messages(p_user uuid,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
returns table(id uuid,sequence_no bigint,role text,participant_id text,content text)
language sql stable set search_path='' as $$
 select m.id,m.sequence_no,m.role,m.participant_id,m.content
 from public.multi_memory_messages m
 where m.user_id=p_user and m.chat_id=p_chat and m.branch_id=p_branch
 and (p_before is null or m.sequence_no<p_before)
 order by m.sequence_no desc limit greatest(1,least(p_limit,20));
$$;
revoke all on function public.multi_list_chats(uuid),public.multi_restore_messages(uuid,uuid,uuid,bigint,integer) from public,anon,authenticated;
grant execute on function public.multi_list_chats(uuid),public.multi_restore_messages(uuid,uuid,uuid,bigint,integer) to service_role;
commit;
