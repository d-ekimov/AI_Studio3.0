begin;
create function public.multi_create_owner_round(p_user uuid,p_chat uuid,p_branch uuid,p_round uuid,p_plan jsonb)
returns uuid language plpgsql set search_path='' as $$
declare prior jsonb; existing public.multi_rounds%rowtype; next_seq bigint;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_branch::text,0));
 insert into public.multi_memory_chats(id,user_id) values(p_chat,p_user) on conflict(id) do nothing;
 if not exists(select 1 from public.multi_memory_chats where id=p_chat and user_id=p_user) then raise exception 'chat_scope'; end if;
 insert into public.multi_memory_branches(id,chat_id,user_id) values(p_branch,p_chat,p_user) on conflict(id) do nothing;
 if not exists(select 1 from public.multi_memory_branches where id=p_branch and chat_id=p_chat and user_id=p_user) then raise exception 'branch_scope'; end if;
 select * into existing from public.multi_rounds where id=p_round;
 if found then
  if existing.user_id=p_user and existing.chat_id=p_chat and existing.branch_id=p_branch and existing.plan=p_plan then return p_round; end if;
  raise exception 'round_conflict';
 end if;
 if exists(select 1 from public.multi_rounds where branch_id=p_branch and status in ('ready','claimed','settlement_unknown')) then raise exception 'round_pending'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'role',role,'modelId',participant_id,'text',content) order by sequence_no),'[]'::jsonb) into prior
 from (select * from public.multi_memory_messages where branch_id=p_branch and chat_id=p_chat and user_id=p_user order by sequence_no desc limit 500) m;
 select coalesce(max(sequence_no),-1)+1 into next_seq from public.multi_memory_messages where branch_id=p_branch;
 insert into public.multi_rounds(id,user_id,chat_id,branch_id,plan,previous) values(p_round,p_user,p_chat,p_branch,p_plan,prior);
 insert into public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,content) values(p_branch,p_chat,p_user,next_seq,'user',p_plan->>'prompt');
 return p_round;
end;
$$;
revoke all on function public.multi_create_owner_round(uuid,uuid,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.multi_create_owner_round(uuid,uuid,uuid,uuid,jsonb) to service_role;
commit;
