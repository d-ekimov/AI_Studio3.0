begin;
create or replace function public.multi_finish(p_round uuid,p_user uuid,p_attempt uuid,p_reply jsonb) returns setof public.multi_rounds
language plpgsql set search_path='' as $$
declare r public.multi_rounds%rowtype; next_seq bigint;
begin
 select * into r from public.multi_rounds where id=p_round and user_id=p_user;
 if not found then return; end if;
 perform pg_advisory_xact_lock(hashtextextended(r.branch_id::text,0));
 update public.multi_rounds set replies=replies||jsonb_build_array(p_reply),
 status=case when jsonb_array_length(replies)+1=jsonb_array_length(plan->'participants') then 'completed' else 'ready' end,
 attempt_id=null,updated_at=now()
 where id=p_round and user_id=p_user and status='claimed' and attempt_id=p_attempt
 and p_reply->>'modelId'=plan->'participants'->jsonb_array_length(replies)->>'modelId'
 and length(p_reply->>'text') between 1 and 100000 returning * into r;
 if not found then return; end if;
 select coalesce(max(sequence_no),-1)+1 into next_seq from public.multi_memory_messages where branch_id=r.branch_id;
 insert into public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,participant_id,content)
 values(r.branch_id,r.chat_id,r.user_id,next_seq,'assistant',p_reply->>'modelId',p_reply->>'text');
 return next r;
end;
$$;
commit;
