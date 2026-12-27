-- Additive, review-only SQL. Apply once after production backup, schema comparison and explicit approval.
begin;
alter table public.multi_rounds add column if not exists step_cursor integer;
alter table public.multi_rounds add column if not exists steps jsonb;
alter table public.multi_rounds add column if not exists stop_requested boolean not null default false;
alter table public.multi_rounds add column if not exists created_at timestamptz;
alter table public.multi_memory_chats add column if not exists title text;
alter table public.multi_memory_chats add column if not exists pinned boolean not null default false;
alter table public.multi_memory_messages add column if not exists round_id uuid;
alter table public.multi_memory_messages add column if not exists speaker text;
alter table public.multi_memory_messages add column if not exists avatar text;
create table if not exists public.multi_041_attempts(
 id uuid primary key,round_id uuid not null references public.multi_rounds(id) on delete cascade,
 step_index integer not null check(step_index between 0 and 14),model_id text not null,
 status text not null check(status in ('preparing','sent','received','completed','failed','unknown','stopped','skipped')),
 reason text,provider_ref text,http_status integer, reported_model text, response jsonb,
 started_at timestamptz not null default clock_timestamp(),sent_at timestamptz,finished_at timestamptz
);
alter table public.multi_041_attempts enable row level security;
revoke all on public.multi_041_attempts from public,anon,authenticated;
grant select,insert,update,delete on public.multi_041_attempts to service_role;
create index if not exists multi_041_attempt_round_idx on public.multi_041_attempts(round_id,step_index);
create index if not exists multi_041_round_branch_idx on public.multi_rounds(branch_id,updated_at desc);
create index if not exists multi_041_round_chat_idx on public.multi_rounds(chat_id,user_id);
create index if not exists multi_041_chat_owner_idx on public.multi_memory_chats(user_id,pinned,id);
-- Recover old round attribution only if exact ordered user prompt and every stored
-- reply match. Otherwise keep null (=legacy, unverified attribution).
with groups as (
 select m.*,count(*) filter(where role='user') over(partition by branch_id order by sequence_no) as grp
 from public.multi_memory_messages m where round_id is null
), rs as (
 select r.*,row_number() over(partition by branch_id order by updated_at,id) as grp
 from public.multi_rounds r
), good as (
 select r.id,r.plan,r.branch_id,r.grp,min(g.created_at) as created_at
 from rs r join groups g on g.branch_id=r.branch_id and g.grp=r.grp and g.user_id=r.user_id and g.chat_id=r.chat_id
 group by r.id,r.plan,r.replies,r.branch_id,r.grp
 having count(*)=jsonb_array_length(r.replies)+1
 and count(*) filter(where g.role='user' and g.content=r.plan->>'prompt')=1
 and coalesce(jsonb_agg(jsonb_build_object('modelId',g.participant_id,'text',g.content) order by g.sequence_no) filter(where g.role='assistant'),'[]'::jsonb)
 = (select coalesce(jsonb_agg(jsonb_build_object('modelId',v->>'modelId','text',v->>'text') order by ord),'[]'::jsonb) from jsonb_array_elements(r.replies) with ordinality t(v,ord))
), upd as (
 update public.multi_memory_messages m set round_id=r.id,
 speaker=case when m.role='assistant' then (select p->>'name' from jsonb_array_elements(r.plan->'participants') p where p->>'modelId'=m.participant_id limit 1) end,
 avatar=case when m.role='assistant' then (select p->>'avatar' from jsonb_array_elements(r.plan->'participants') p where p->>'modelId'=m.participant_id limit 1) end
 from groups g join good r on r.branch_id=g.branch_id and r.grp=g.grp
 where m.id=g.id returning m.round_id
)
update public.multi_rounds r set created_at=g.created_at from good g where r.id=g.id and r.created_at is null;
-- A chat lock serializes destructive operations and all new transitions.
-- A caller-supplied user id is accepted only from the verified edge service role.
create or replace function public.multi_041_init(p_round uuid,p_user uuid)
returns public.multi_rounds language plpgsql set search_path='' as $$
declare r public.multi_rounds%rowtype; i int; n int; attrs jsonb; s text; shadow uuid;
begin
 select chat_id into shadow from public.multi_rounds where id=p_round and user_id=p_user;
 if not found then return null; end if;
 perform pg_advisory_xact_lock(hashtextextended(shadow::text,41));
 select * into r from public.multi_rounds where id=p_round and user_id=p_user for update;
 if not found then return null; end if;
 if r.steps is not null then return r; end if;
 i:=jsonb_array_length(r.replies); n:=jsonb_array_length(r.plan->'participants');
 select jsonb_agg(jsonb_build_object('index',ord-1,'modelId',p->>'modelId','status',
 case when ord<=i then 'completed' when ord=i+1 and r.status='claimed' then 'sent'
 when ord=i+1 and r.status='settlement_unknown' then 'unknown'
 when ord=i+1 and r.status='stopped' then 'failed' else 'waiting' end)
 ||case when ord=i+1 and r.status in ('claimed','settlement_unknown') then jsonb_build_object('attemptId',r.attempt_id,'startedAt',r.updated_at,'reason',r.reason) when ord=i+1 and r.status='stopped' then jsonb_build_object('reason',coalesce(r.reason,'legacy_stopped')) else '{}'::jsonb end order by ord)
 into attrs from jsonb_array_elements(r.plan->'participants') with ordinality t(p,ord);
 if r.status in ('claimed','settlement_unknown') and r.attempt_id is not null and i<n then
  s:=case when r.status='claimed' then 'sent' else 'unknown' end;
  insert into public.multi_041_attempts(id,round_id,step_index,model_id,status,reason,started_at,sent_at,finished_at)
  values(r.attempt_id,r.id,i,r.plan->'participants'->i->>'modelId',s,r.reason,r.updated_at,r.updated_at,case when s='unknown' then r.updated_at end)
  on conflict(id) do nothing;
 end if;
 update public.multi_rounds set step_cursor=i,steps=attrs where id=p_round and user_id=p_user returning * into r;
 return r;
end $$;
create or replace function public.multi_041_create(p_user uuid,p_chat uuid,p_branch uuid,p_round uuid,p_plan jsonb)
returns uuid language plpgsql set search_path='' as $$
declare r public.multi_rounds%rowtype; prior jsonb; next_seq bigint; n int; at_time timestamptz:=clock_timestamp(); new_message uuid; mem uuid; explicit_memory text;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_user::text,42));
 perform pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 insert into public.multi_memory_chats(id,user_id) values(p_chat,p_user) on conflict(id) do nothing;
 if not exists(select 1 from public.multi_memory_chats where id=p_chat and user_id=p_user) then raise exception 'chat_scope';end if;
 insert into public.multi_memory_branches(id,chat_id,user_id) values(p_branch,p_chat,p_user) on conflict(id) do nothing;
 if not exists(select 1 from public.multi_memory_branches where id=p_branch and chat_id=p_chat and user_id=p_user) then raise exception 'branch_scope';end if;
 select * into r from public.multi_rounds where id=p_round;
 if found then
  if r.user_id=p_user and r.chat_id=p_chat and r.branch_id=p_branch and r.plan=p_plan then return r.id;end if;
  raise exception 'round_conflict';
 end if;
 if exists(select 1 from public.multi_rounds where branch_id=p_branch and status in ('ready','claimed','settlement_unknown')) then raise exception 'round_pending';end if;
 at_time:=clock_timestamp();
 n:=case p_plan->>'historyMode' when 'economy' then 100 when 'extended' then 500 else 200 end;
 -- Bounded snapshot; original data is never truncated in history.
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'role',role,'modelId',participant_id,'text',visible_text,'truncated',truncated) order by sequence_no),'[]'::jsonb) into prior
 from (select *,sum(length(visible_text)+200) over(order by sequence_no desc) as used from
  (select id,role,participant_id,sequence_no,left(content,12000) as visible_text,length(content)>12000 as truncated
   from public.multi_memory_messages where branch_id=p_branch and chat_id=p_chat and user_id=p_user order by sequence_no desc limit n) m) bounded where used<=60000;
 if p_plan->>'sharePreviousRounds'='false' then prior:='[]'::jsonb;end if;
 select coalesce(max(sequence_no),-1)+1 into next_seq from public.multi_memory_messages where branch_id=p_branch and user_id=p_user;
 insert into public.multi_rounds(id,user_id,chat_id,branch_id,plan,previous,created_at,updated_at) values(p_round,p_user,p_chat,p_branch,p_plan,prior,at_time,at_time);
 insert into public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,content,round_id,created_at) values(p_branch,p_chat,p_user,next_seq,'user',p_plan->>'prompt',p_round,at_time) returning id into new_message;
 -- Only explicit remember requests, copied exactly from user message. No fabricated facts
 -- and no paid extraction. The record is scoped to the chat and linked to its source.
 if p_plan->>'sharePreviousRounds'<>'false' and p_plan->>'prompt' ~* '^(remember|запомни)([ :]|$)' then
  explicit_memory:=p_plan->>'prompt';
  select id into mem from public.multi_memory_records where user_id=p_user and chat_id=p_chat and branch_id=p_branch and visibility='shared' and active and content=explicit_memory limit 1;
  if mem is null then insert into public.multi_memory_records(branch_id,chat_id,user_id,visibility,content,pinned) values(p_branch,p_chat,p_user,'shared',explicit_memory,true) returning id into mem;end if;
  insert into public.multi_memory_sources(memory_id,message_id,branch_id,chat_id,user_id) values(mem,new_message,p_branch,p_chat,p_user) on conflict do nothing;
 end if;
 r:=public.multi_041_init(p_round,p_user);
 return r.id;
end $$;
create or replace function public.multi_041_step(p_round uuid,p_user uuid,p_action text,p_attempt uuid default null,p_result jsonb default '{}'::jsonb)
returns setof public.multi_rounds language plpgsql set search_path='' as $$
declare r public.multi_rounds%rowtype; i int; n int; curr jsonb; st text; next_status text; next_seq bigint; now_at timestamptz:=clock_timestamp(); a uuid; detail text; v_provider_ref text; http_code int; v_reported_model text;
begin
 r:=public.multi_041_init(p_round,p_user); if r.id is null then return; end if;
 now_at:=clock_timestamp();
 i:=r.step_cursor; n:=jsonb_array_length(r.plan->'participants'); curr:=r.steps->i; st:=curr->>'status'; detail:=left(coalesce(p_result->>'reason',''),80);
 v_provider_ref:=case when p_result->>'providerRef' ~ '^[A-Za-z0-9._:/-]{1,160}$' then p_result->>'providerRef' end;
 v_reported_model:=case when p_result->>'reportedModel' ~ '^[A-Za-z0-9._:/-]{1,160}$' then p_result->>'reportedModel' end;
 http_code:=case when p_result->>'httpStatus' ~ '^[1-5][0-9]{2}$' then (p_result->>'httpStatus')::int end;
 -- A stale preparing claim had no dispatch. A stale sent claim is ambiguous.
 -- The claim cannot later send once its attempt has been invalidated.
 if r.status='claimed' and st<>'received' and r.updated_at<now_at-interval '4 minutes' then
  if st='preparing' then
   detail:='not_dispatched'; next_status:='failed'; r.status:='stopped';
  else
   detail:='provider_timeout_unknown';next_status:='unknown';r.status:='settlement_unknown';
  end if;
  update public.multi_041_attempts set status=next_status,reason=detail,finished_at=now_at where id=r.attempt_id;
  r.steps:=jsonb_set(r.steps,array[i::text],curr||jsonb_build_object('status',next_status,'reason',detail,'finishedAt',now_at));
  r.reason:=detail;r.updated_at:=now_at;
  if next_status='failed' then r.attempt_id:=null; end if;
  update public.multi_rounds set status=r.status,reason=r.reason,steps=r.steps,attempt_id=r.attempt_id,updated_at=now_at where id=r.id;
  curr:=r.steps->i;st:=curr->>'status';
 end if;
 if p_action='status' then
  -- Replay only local persistence from the durable received payload, never the provider.
  if r.status='claimed' and st='received' then
   return query select * from public.multi_041_step(p_round,p_user,'finish',r.attempt_id,'{}'::jsonb);
   return;
  end if;
  return next r; return;
 end if;
 if p_action in ('claim','resume','retry','skip','reconcile') and p_result ? 'index' and (p_result->>'index')::integer is distinct from i then return;end if;
 -- Continue/retry only the latest round of a branch; never interleave histories.
 if p_action in ('claim','resume','retry','skip','reconcile') and exists(
 select 1 from public.multi_rounds x where x.branch_id=r.branch_id and x.user_id=p_user and x.id<>r.id
 and coalesce(x.created_at,x.updated_at)>coalesce(r.created_at,r.updated_at)) then return; end if;
 if p_action='claim' then
  if r.status<>'ready' or i>=n or st not in ('waiting','stopped') or r.stop_requested then return; end if;
  a:=gen_random_uuid();
  insert into public.multi_041_attempts(id,round_id,step_index,model_id,status,started_at)
   values(a,r.id,i,curr->>'modelId','preparing',now_at);
  r.steps:=jsonb_set(r.steps,array[i::text],jsonb_build_object('index',i,'modelId',curr->>'modelId','status','preparing','attemptId',a,'startedAt',now_at));
  r.status:='claimed';r.attempt_id:=a;r.reason:=null;
 elsif p_action='sent' then
  if r.status<>'claimed' or r.attempt_id is distinct from p_attempt or st<>'preparing' or r.stop_requested then return; end if;
  update public.multi_041_attempts set status='sent',sent_at=now_at where id=p_attempt and status='preparing';
  if not found then return; end if;
  r.steps:=jsonb_set(r.steps,array[i::text],curr||jsonb_build_object('status','sent','sentAt',now_at));
 elsif p_action='receive' then
  if r.status<>'claimed' or r.attempt_id is distinct from p_attempt or st<>'sent' or i>=n
   or p_result->>'modelId' is distinct from curr->>'modelId' or coalesce(length(p_result->>'text'),0) not between 1 and 100000 then return;end if;
  update public.multi_041_attempts set status='received',provider_ref=v_provider_ref,http_status=http_code,reported_model=v_reported_model,response=p_result where id=p_attempt and status='sent';
  if not found then return;end if;
  r.steps:=jsonb_set(r.steps,array[i::text],curr||jsonb_build_object('status','received','receivedAt',now_at,'providerRef',v_provider_ref,'reportedModel',v_reported_model));
 elsif p_action='finish' then
  if r.status<>'claimed' or r.attempt_id is distinct from p_attempt or st<>'received' or i>=n then return;end if;
  select response,provider_ref into p_result,v_provider_ref from public.multi_041_attempts where id=p_attempt and status='received';
  if not found or p_result->>'modelId' is distinct from curr->>'modelId' or coalesce(length(p_result->>'text'),0) not between 1 and 100000 then return;end if;
  update public.multi_041_attempts set status='completed',finished_at=now_at,response=null where id=p_attempt and status='received';
  r.replies:=r.replies||jsonb_build_array((p_result-'reason'-'httpStatus')||jsonb_build_object('index',i));
  select coalesce(max(sequence_no),-1)+1 into next_seq from public.multi_memory_messages where branch_id=r.branch_id and user_id=p_user;
  insert into public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,participant_id,content,round_id,speaker,avatar)
  values(r.branch_id,r.chat_id,r.user_id,next_seq,'assistant',curr->>'modelId',p_result->>'text',r.id,r.plan->'participants'->i->>'name',r.plan->'participants'->i->>'avatar');
  r.steps:=jsonb_set(r.steps,array[i::text],curr||jsonb_build_object('status','completed','finishedAt',now_at,'providerRef',v_provider_ref));
  r.step_cursor:=i+1;r.attempt_id:=null;
  r.status:=case when r.step_cursor=n then 'completed' when r.stop_requested then 'stopped' else 'ready' end;
  r.reason:=case when r.status='stopped' then 'owner_stopped' end;
 elsif p_action in ('failed','unknown') then
  if r.status<>'claimed' or r.attempt_id is distinct from p_attempt
   or st not in ('preparing','sent') or (p_action='unknown' and st<>'sent') then return; end if;
  if p_action='failed' and st='sent' and detail<>'provider_rejected' then return; end if;
  update public.multi_041_attempts set status=p_action,reason=detail,provider_ref=v_provider_ref,http_status=http_code,reported_model=v_reported_model,finished_at=now_at where id=p_attempt;
  r.steps:=jsonb_set(r.steps,array[i::text],curr||jsonb_build_object('status',p_action,'reason',detail,'finishedAt',now_at,'providerRef',v_provider_ref,'httpStatus',http_code,'reportedModel',v_reported_model));
  r.status:=case when p_action='unknown' then 'settlement_unknown' else 'stopped' end;
  r.reason:=detail;
  if p_action='failed' then r.attempt_id:=null; end if;
 elsif p_action='stop' then
  if r.status in ('completed','stopped','settlement_unknown') then return next r;return;end if;
  r.stop_requested:=true;
  if r.status='ready' or (r.status='claimed' and st='preparing') then
   if r.attempt_id is not null then update public.multi_041_attempts set status='stopped',reason='owner_stopped',finished_at=now_at where id=r.attempt_id;end if;
   r.steps:=jsonb_set(r.steps,array[i::text],curr||jsonb_build_object('status','stopped','reason','owner_stopped','finishedAt',now_at));
   r.status:='stopped';r.reason:='owner_stopped';r.attempt_id:=null;
  end if;
 elsif p_action in ('resume','retry') then
  if r.status<>'stopped' or i>=n or (p_action='resume' and r.reason is distinct from 'owner_stopped') or
   (p_action='retry' and st<>'failed') then return;end if;
  r.steps:=jsonb_set(r.steps,array[i::text],jsonb_build_object('index',i,'modelId',curr->>'modelId','status','waiting'));
  r.status:='ready';r.reason:=null;r.attempt_id:=null;r.stop_requested:=false;
 elsif p_action in ('skip','reconcile') then
  if i>=n or (p_action='skip' and (r.status<>'stopped' or st<>'failed')) or (p_action='reconcile' and (r.status<>'settlement_unknown' or st<>'unknown')) then return;end if;
  detail:=case when p_action='reconcile' then 'owner_acknowledged_unknown' else 'owner_skipped_failure' end;
  -- Keep uncertain provider attempts uncertain in the durable ledger.
  r.steps:=jsonb_set(r.steps,array[i::text],curr||jsonb_build_object('status','skipped','reason',detail,'finishedAt',now_at));
  r.step_cursor:=i+1;r.status:=case when r.step_cursor=n then 'completed' else 'ready' end;
  r.reason:=null;r.attempt_id:=null;r.stop_requested:=false;
 else raise exception 'unsupported_action';
 end if;
 update public.multi_rounds set step_cursor=r.step_cursor,steps=r.steps,status=r.status,reason=r.reason,
 attempt_id=r.attempt_id,stop_requested=r.stop_requested,replies=r.replies,updated_at=now_at
 where id=r.id and user_id=p_user returning * into r;
 return next r;
end $$;
-- Durable history/listing metadata; exact cursor and branch owner scope.
create or replace function public.multi_041_list(p_user uuid,p_query text,p_before timestamptz,p_chat uuid,p_branch uuid,p_pinned boolean,p_limit integer)
returns table(chat_id uuid,branch_id uuid,updated_at timestamptz,title text,participants jsonb,history_mode text,share_previous boolean,round_id uuid,round_status text,pinned boolean,created_at timestamptz,last_message text,participant_count integer)
language sql stable set search_path='' as $$
 select b.chat_id,b.id,r.updated_at,coalesce(c.title,left(first_msg.content,120),left(r.plan->>'prompt',120)),r.plan->'participants',
 coalesce(r.plan->>'historyMode','standard'),coalesce((r.plan->>'sharePreviousRounds')::boolean,true),r.id,r.status,c.pinned,c.created_at,left(last_msg.content,250),jsonb_array_length(r.plan->'participants')
 from public.multi_memory_branches b
 join public.multi_memory_chats c on c.id=b.chat_id and c.user_id=p_user
 join lateral(select x.id,x.updated_at,x.plan,x.status from public.multi_rounds x where x.branch_id=b.id and x.user_id=p_user order by x.updated_at desc,x.id desc limit 1) r on true
 left join lateral(select content from public.multi_memory_messages m where m.branch_id=b.id and m.user_id=p_user order by m.sequence_no limit 1) first_msg on true
 left join lateral(select content from public.multi_memory_messages m where m.branch_id=b.id and m.user_id=p_user order by m.sequence_no desc limit 1) last_msg on true
 where b.user_id=p_user and (coalesce(p_query,'')='' or position(lower(p_query) in lower(coalesce(c.title,first_msg.content,r.plan->>'prompt','')))>0 or exists(select 1 from public.multi_memory_messages sm where sm.user_id=p_user and sm.branch_id=b.id and to_tsvector('simple',sm.content) @@ plainto_tsquery('simple',p_query)))
 and (p_before is null or (c.pinned,r.updated_at,b.chat_id,b.id)<(p_pinned,p_before,p_chat,p_branch))
 order by c.pinned desc,r.updated_at desc,b.chat_id desc,b.id desc limit greatest(1,least(p_limit,101));
$$;
create or replace function public.multi_041_restore(p_user uuid,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
returns table(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz)
language sql stable set search_path='' as $$
 select m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at
 from public.multi_memory_messages m where m.user_id=p_user and m.chat_id=p_chat and m.branch_id=p_branch
 and (p_before is null or m.sequence_no<p_before)
 order by m.sequence_no desc limit greatest(1,least(p_limit,21));
$$;
create or replace function public.multi_041_metadata(p_user uuid,p_chat uuid,p_action text,p_title text,p_pinned boolean)
returns boolean language plpgsql set search_path='' as $$
begin
 perform pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 if p_action='rename' and length(trim(p_title)) between 1 and 120 then
  update public.multi_memory_chats set title=trim(p_title) where id=p_chat and user_id=p_user;
 elsif p_action='pin' and p_pinned is not null then
  update public.multi_memory_chats set pinned=p_pinned where id=p_chat and user_id=p_user;
 else return false;end if;
 return found;
end $$;
create or replace function public.multi_041_delete(p_user uuid,p_chats uuid[])
returns integer language plpgsql set search_path='' as $$
declare item uuid;n int;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_user::text,42));
 if p_chats is null then select coalesce(array_agg(id),'{}'::uuid[]) into p_chats from public.multi_memory_chats where user_id=p_user;end if;
 n:=cardinality(p_chats);if n=0 then return 0;end if;
 if n<>(select count(distinct x) from unnest(p_chats) x) then raise exception 'invalid_chats';end if;
 for item in select x from unnest(p_chats) x order by x loop perform pg_advisory_xact_lock(hashtextextended(item::text,41));end loop;
 if n<>(select count(*) from public.multi_memory_chats where id=any(p_chats) and user_id=p_user) then raise exception 'chat_scope';end if;
 if exists(select 1 from public.multi_rounds where chat_id=any(p_chats) and user_id=p_user and status in ('ready','claimed','settlement_unknown')) then raise exception 'round_pending';end if;
 delete from public.multi_memory_chats where id=any(p_chats) and user_id=p_user;
 get diagnostics n=row_count;return n;
end $$;
create or replace function public.multi_041_version() returns integer language sql stable set search_path='' as $$ select 1; $$;
revoke all on function public.multi_041_version() from public,anon,authenticated;
grant execute on function public.multi_041_version() to service_role;
revoke all on function public.multi_041_init(uuid,uuid),public.multi_041_create(uuid,uuid,uuid,uuid,jsonb),public.multi_041_step(uuid,uuid,text,uuid,jsonb),public.multi_041_list(uuid,text,timestamptz,uuid,uuid,boolean,integer),public.multi_041_restore(uuid,uuid,uuid,bigint,integer),public.multi_041_metadata(uuid,uuid,text,text,boolean),public.multi_041_delete(uuid,uuid[]) from public,anon,authenticated;
grant execute on function public.multi_041_init(uuid,uuid),public.multi_041_create(uuid,uuid,uuid,uuid,jsonb),public.multi_041_step(uuid,uuid,text,uuid,jsonb),public.multi_041_list(uuid,text,timestamptz,uuid,uuid,boolean,integer),public.multi_041_restore(uuid,uuid,uuid,bigint,integer),public.multi_041_metadata(uuid,uuid,text,text,boolean),public.multi_041_delete(uuid,uuid[]) to service_role;
commit;