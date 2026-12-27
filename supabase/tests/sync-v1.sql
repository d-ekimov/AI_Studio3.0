\echo 'Synthetic compatibility and isolation tests'
begin;
-- Seed only synthetic research receipts; actual migration creates the guards.
insert into public.research_jobs(id,user_id,chat_id,request_id,query,mode,budget) values
 ('11111111-1111-4111-8111-111111111115','11111111-1111-4111-8111-111111111111','11111111-1111-4111-8111-111111111113','11111111-1111-4111-8111-111111111116','fixture A','web',2),
 ('22222222-2222-4222-8222-222222222226','22222222-2222-4222-8222-222222222222','22222222-2222-4222-8222-222222222224','22222222-2222-4222-8222-222222222227','fixture B','web',2);
insert into public.research_jobs(id,user_id,multi_chat_id,request_id,query,mode,budget) values
 ('11111111-1111-4111-8111-111111111117','11111111-1111-4111-8111-111111111111','11111111-1111-4111-8111-111111111114','11111111-1111-4111-8111-111111111118','fixture multi A','web',2);
do $$begin
  if has_function_privilege('anon','public.ai_sync_import_v1(uuid,text,text,jsonb,boolean,boolean)','execute') then raise exception 'anon execute granted';end if;
  if has_table_privilege('authenticated','public.ai_sync_import_map','update') or has_table_privilege('authenticated','public.ai_sync_import_map','delete') then raise exception 'mapping mutable';end if;
end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $$
declare ns constant uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  response jsonb; old_id uuid; msg_id uuid; task_id uuid; second_chat uuid;
begin
  -- Existing legacy web same-owner writes remain possible.
  insert into public.ai_tasks(user_id,project_id,title) values(auth.uid(),'11111111-1111-4111-8111-111111111112','valid own task') returning id into task_id;
  begin
    insert into public.ai_tasks(user_id,project_id,title) values(auth.uid(),'22222222-2222-4222-8222-222222222223','foreign project');
    raise exception 'cross-owner insertion succeeded';
  exception when insufficient_privilege then null;end;
  begin
    update public.ai_tasks set project_id='22222222-2222-4222-8222-222222222223' where id=task_id;
    raise exception 'cross-owner update succeeded';
  exception when insufficient_privilege then null;end;
  update public.ai_tasks set project_id=null where id=task_id;
  insert into public.ai_messages(chat_id,role,content,research_job_id) values('11111111-1111-4111-8111-111111111113','user','legacy own research','11111111-1111-4111-8111-111111111115');
  insert into public.multi_ai_messages(chat_id,role,speaker,content,model_key,research_job_id) values
    ('11111111-1111-4111-8111-111111111114','assistant','legacy','answer','chatgpt','11111111-1111-4111-8111-111111111117');
  begin
    insert into public.ai_messages(chat_id,role,content,research_job_id) values('11111111-1111-4111-8111-111111111113','user','bad','22222222-2222-4222-8222-222222222226');
    raise exception 'foreign research association succeeded';
  exception when raise_exception then
    if sqlerrm <> 'Research outside this conversation' then raise;end if;
  end;
  begin
    insert into public.multi_ai_messages(chat_id,role,speaker,content,model_key,research_job_id) values
      ('11111111-1111-4111-8111-111111111114','assistant','legacy','bad','chatgpt','11111111-1111-4111-8111-111111111115');
    raise exception 'same owner wrong chat kind association succeeded';
  exception when raise_exception then
    if sqlerrm <> 'Research outside this conversation' then raise;end if;
  end;
  begin
    insert into public.multi_ai_messages(chat_id,role,speaker,content,model_key)
      values('11111111-1111-4111-8111-111111111114','assistant','new','bad','gpt-4-1-mini');
    raise exception 'legacy model constraint unexpectedly removed';
  exception when check_violation then null;end;
  -- Explicit consent and temporary exclusion, no receipts written.
  response := public.ai_sync_import_v1(ns,'chat','no-consent','{"title":"no","model":"chatgpt"}',false,false);
  if response->>'status' <> 'consent_required' then raise exception 'consent guard';end if;
  response := public.ai_sync_import_v1(ns,'chat','temp','{"title":"no","model":"chatgpt"}',true,true);
  if response->>'status' <> 'temporary_excluded' then raise exception 'temporary guard';end if;
  response := public.ai_sync_import_v1(ns,'chat','temp-null','{"title":"no","model":"chatgpt"}',true,null);
  if response->>'status' <> 'temporary_excluded' then raise exception 'unknown temporary guard';end if;
  if exists(select 1 from public.ai_sync_import_map) then raise exception 'guard wrote receipts';end if;
  response := public.ai_sync_import_v1(ns,'chat','unsupported','{"title":"no","model":"gpt-4-1-mini"}',true,false);
  if response->>'status' <> 'unsupported_model' then raise exception 'unsupported model mapped';end if;
  response := public.ai_sync_import_v1(ns,'chat','spoof','{"title":"no","model":"chatgpt","user_id":"22222222-2222-4222-8222-222222222222"}',true,false);
  if response->>'status' <> 'invalid' then raise exception 'accepted extra identity';end if;
  response := public.ai_sync_import_v1(ns,'message','orphan','{"chat_local_id":"missing","role":"user","content":"x"}',true,false);
  if response->>'status' <> 'parent_missing' then raise exception 'orphan import';end if;
  -- Stable-to-legacy exact mapping and create/replay semantics.
  response := public.ai_sync_import_v1(ns,'chat','chat1','{"title":"My local chat","model":"gpt-6-sol"}',true,false);
  if response->>'status' <> 'created' then raise exception 'chat create: %',response;end if;
  old_id := (response->>'id')::uuid;
  if not exists(select 1 from public.ai_chats where id=old_id and model='chatgpt' and user_id=auth.uid()) then raise exception 'legacy mapping wrong';end if;
  response := public.ai_sync_import_v1(ns,'chat','chat1','{"title":"My local chat","model":"chatgpt"}',true,false);
  if response->>'status' <> 'replayed' or (response->>'id')::uuid <> old_id then raise exception 'chat replay not idempotent';end if;
  response := public.ai_sync_import_v1(ns,'message','message1','{"chat_local_id":"chat1","role":"user","content":"local message"}',true,false);
  if response->>'status' <> 'created' then raise exception 'message create';end if;
  msg_id := (response->>'id')::uuid;
  response := public.ai_sync_import_v1(ns,'message','message1','{"chat_local_id":"chat1","role":"user","content":"local message"}',true,false);
  if response->>'status' <> 'replayed' or (response->>'id')::uuid <> msg_id then raise exception 'message replay not idempotent';end if;
  response := public.ai_sync_import_v1(ns,'message','message1','{"chat_local_id":"chat1","role":"user","content":"different"}',true,false);
  if response->>'status' <> 'conflict' then raise exception 'conflicting local payload not reported';end if;
  response := public.ai_sync_import_v1(ns,'message','forged','{"chat_local_id":"chat1","role":"user","content":"x","research_job_id":"11111111-1111-4111-8111-111111111115"}',true,false);
  if response->>'status' <> 'invalid' then raise exception 'unapproved research import';end if;
  update public.ai_messages set content='remote edit' where id=msg_id;
  response := public.ai_sync_import_v1(ns,'message','message1','{"chat_local_id":"chat1","role":"user","content":"local message"}',true,false);
  if response->>'status' <> 'conflict' or not exists(select 1 from public.ai_messages where id=msg_id and content='remote edit') then raise exception 'remote edit overwritten';end if;
  update public.ai_chats set title='remote rename' where id=old_id;
  response := public.ai_sync_import_v1(ns,'chat','chat1','{"title":"My local chat","model":"gpt-6-sol"}',true,false);
  if response->>'status' <> 'conflict' or not exists(select 1 from public.ai_chats where id=old_id and title='remote rename') then raise exception 'remote rename overwritten';end if;
  -- A user-deleted record remains deleted; mapping receipt prevents resurrection.
  delete from public.ai_chats where id=old_id;
  response := public.ai_sync_import_v1(ns,'chat','chat1','{"title":"My local chat","model":"gpt-6-sol"}',true,false);
  if response->>'status' <> 'conflict' or exists(select 1 from public.ai_chats where id=old_id) then raise exception 'chat resurrected';end if;
  response := public.ai_sync_import_v1(ns,'message','message1','{"chat_local_id":"chat1","role":"user","content":"local message"}',true,false);
  if response->>'status' <> 'conflict' then raise exception 'message resurrected';end if;
  -- Direct map insertion cannot bind someone else's object, even knowing UUID.
  begin
    insert into public.ai_sync_import_map(user_id,source_namespace,entity_kind,local_id,target_id)
      values(auth.uid(),ns,'chat','forged','22222222-2222-4222-8222-222222222224');
    raise exception 'foreign target linked';
  exception when insufficient_privilege then null;end;
  response := public.ai_sync_import_v1(ns,'chat','account-a','{"title":"A only","model":"chatgpt"}',true,false);
  if response->>'status' <> 'created' then raise exception 'A create';end if;
  perform set_config('sync.test.account_a_id',response->>'id',true);
end$$;
\echo 'PASS same-owner legacy writes, existing research guards, foreign task deny, temporary and consent, idempotent import, no overwrite or resurrection'
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
do $$
declare ns constant uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'; response jsonb;
begin
  if exists(select 1 from public.ai_sync_import_map where local_id='account-a') then raise exception 'foreign receipt leaked';end if;
  if exists(select 1 from public.ai_chats where id=current_setting('sync.test.account_a_id')::uuid) then raise exception 'foreign chat leaked';end if;
  response := public.ai_sync_import_v1(ns,'message','orphan','{"chat_local_id":"account-a","role":"user","content":"x"}',true,false);
  if response->>'status' <> 'parent_missing' then raise exception 'foreign parent resolved';end if;
  response := public.ai_sync_import_v1(ns,'chat','account-a','{"title":"B only","model":"chatgpt"}',true,false);
  if response->>'status' <> 'created' or response->>'id'=current_setting('sync.test.account_a_id') then raise exception 'same local id crossed accounts';end if;
end$$;
\echo 'PASS two-account isolation and same local ID independently imported'
rollback;
