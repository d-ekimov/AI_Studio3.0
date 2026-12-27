begin;
create table public.multi_rounds (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null,
 chat_id uuid not null,
 branch_id uuid not null,
 plan jsonb not null check(jsonb_typeof(plan->'participants')='array' and jsonb_array_length(plan->'participants') between 2 and 15),
 previous jsonb not null default '[]',
 replies jsonb not null default '[]' check(jsonb_typeof(replies)='array'),
 status text not null default 'ready' check(status in ('ready','claimed','completed','stopped','settlement_unknown')),
 attempt_id uuid,
 reason text,
 updated_at timestamptz not null default now(),
 foreign key(branch_id,chat_id,user_id) references public.multi_memory_branches(id,chat_id,user_id) on delete cascade
);
alter table public.multi_rounds enable row level security;
revoke all on public.multi_rounds from public,anon,authenticated;
grant select,insert,update,delete on public.multi_rounds to service_role;
create function public.multi_claim(p_round uuid,p_user uuid,p_index integer) returns uuid
language sql set search_path='' as $$
 update public.multi_rounds set status='claimed',attempt_id=gen_random_uuid(),updated_at=now()
 where id=p_round and user_id=p_user and status='ready'
 and jsonb_array_length(replies)=p_index and p_index<jsonb_array_length(plan->'participants')
 returning attempt_id;
$$;
create function public.multi_finish(p_round uuid,p_user uuid,p_attempt uuid,p_reply jsonb) returns setof public.multi_rounds
language sql set search_path='' as $$
 update public.multi_rounds set replies=replies||jsonb_build_array(p_reply),
 status=case when jsonb_array_length(replies)+1=jsonb_array_length(plan->'participants') then 'completed' else 'ready' end,
 attempt_id=null,updated_at=now()
 where id=p_round and user_id=p_user and status='claimed' and attempt_id=p_attempt
 and p_reply->>'modelId'=plan->'participants'->jsonb_array_length(replies)->>'modelId'
 and length(p_reply->>'text') between 1 and 100000
 returning *;
$$;
create function public.multi_fail(p_round uuid,p_user uuid,p_attempt uuid) returns setof public.multi_rounds
language sql set search_path='' as $$
 update public.multi_rounds set status='settlement_unknown',reason='settlement_unknown',updated_at=now()
 where id=p_round and user_id=p_user and status='claimed' and attempt_id=p_attempt returning *;
$$;
create function public.multi_stop(p_round uuid,p_user uuid,p_index integer,p_reason text) returns setof public.multi_rounds
language sql set search_path='' as $$
 update public.multi_rounds set status='stopped',reason=p_reason,updated_at=now()
 where id=p_round and user_id=p_user and status='ready' and jsonb_array_length(replies)=p_index returning *;
$$;
revoke all on function public.multi_claim(uuid,uuid,integer),public.multi_finish(uuid,uuid,uuid,jsonb),public.multi_fail(uuid,uuid,uuid),public.multi_stop(uuid,uuid,integer,text) from public,anon,authenticated;
grant execute on function public.multi_claim(uuid,uuid,integer),public.multi_finish(uuid,uuid,uuid,jsonb),public.multi_fail(uuid,uuid,uuid),public.multi_stop(uuid,uuid,integer,text) to service_role;
commit;
