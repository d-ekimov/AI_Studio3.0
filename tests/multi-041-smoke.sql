begin;
set local role service_role;
do $$
declare
 u uuid:='00000000-0000-0000-0000-000000000001'; u2 uuid:='00000000-0000-0000-0000-000000000011';
 c uuid:='00000000-0000-0000-0000-000000000002'; b uuid:='00000000-0000-0000-0000-000000000003';
 r uuid:='00000000-0000-0000-0000-000000000004'; c2 uuid:='00000000-0000-0000-0000-000000000012';
 b2 uuid:='00000000-0000-0000-0000-000000000013'; r2 uuid:='00000000-0000-0000-0000-000000000014';
 attempt uuid; x public.multi_rounds%rowtype; n int; pos bigint; old uuid;
 p jsonb:='{"prompt":"remember archive event","participants":[{"modelId":"first","name":"First","avatar":"star"},{"modelId":"second","name":"Second","avatar":"robot"},{"modelId":"third","name":"Third","avatar":"model"}],"historyMode":"extended","sharePreviousRounds":true}';
begin
 if public.multi_041_version()<>1 then raise exception 'schema version';end if;
 perform public.multi_041_create(u,c,b,r,p);
 perform public.multi_041_create(u,c,b,r,p);
 if (select count(*) from public.multi_memory_messages where branch_id=b)<>1 then raise exception 'duplicate creation';end if;
 if exists(select 1 from public.multi_041_step(r,u2,'status')) then raise exception 'other owner state exposed';end if;
 select * into x from public.multi_041_step(r,u,'claim',null,'{"index":0}');
 if x.status<>'claimed' or x.steps->0->>'status'<>'preparing' or x.attempt_id is null then raise exception 'preparing';end if;
 attempt:=x.attempt_id;
 if exists(select 1 from public.multi_041_step(r,u,'claim',null,'{"index":0}')) then raise exception 'duplicate claim';end if;
 select * into x from public.multi_041_step(r,u,'sent',attempt);
 if x.steps->0->>'status'<>'sent' then raise exception 'dispatch missing';end if;
 select * into x from public.multi_041_step(r,u,'receive',attempt,'{"modelId":"first","text":"first reply","usage":{"total_tokens":12},"providerRef":"trace-test"}');
 if x.steps->0->>'status'<>'received' then raise exception 'receipt missing';end if;
 -- A status read safely finishes a persisted receipt after client/server interruption.
 select * into x from public.multi_041_step(r,u,'status');
 if x.status<>'ready' or x.step_cursor<>1 or x.replies->0->>'index'<>'0' then raise exception 'finish first';end if;
 if exists(select 1 from public.multi_041_step(r,u,'claim',null,'{"index":0}')) then raise exception 'stale advance';end if;
 select * into x from public.multi_041_step(r,u,'claim',null,'{"index":1}');
 attempt:=x.attempt_id;
 perform public.multi_041_step(r,u,'sent',attempt);
 select * into x from public.multi_041_step(r,u,'unknown',attempt,'{"reason":"model_mismatch","httpStatus":200,"reportedModel":"other/second","providerRef":"upstream-test"}');
 if x.status<>'settlement_unknown' or x.steps->1->>'reportedModel'<>'other/second' or jsonb_array_length(x.replies)<>1 then raise exception 'unknown preservation';end if;
 if exists(select 1 from public.multi_041_step(r,u,'retry',null,'{"index":1}')) then raise exception 'unknown retry allowed';end if;
 begin
  perform public.multi_041_delete(u,array[c]);raise exception 'unexpected delete';
 exception when others then if sqlerrm<>'round_pending' then raise;end if;end;
 select * into x from public.multi_041_step(r,u,'reconcile',null,'{"index":1}');
 if x.status<>'ready' or x.step_cursor<>2 or x.steps->1->>'reason'<>'owner_acknowledged_unknown' then raise exception 'manual acknowledgement';end if;
 if exists(select 1 from public.multi_041_step(r,u,'finish',attempt,'{"modelId":"second","text":"late"}')) then raise exception 'stale write';end if;
 select * into x from public.multi_041_step(r,u,'claim',null,'{"index":2}');
 attempt:=x.attempt_id;
 select * into x from public.multi_041_step(r,u,'stop');
 if x.status<>'stopped' then raise exception 'stop before send';end if;
 if exists(select 1 from public.multi_041_step(r,u,'sent',attempt)) then raise exception 'stopped dispatch';end if;
 select * into x from public.multi_041_step(r,u,'resume',null,'{"index":2}');
 if x.status<>'ready' then raise exception 'resume';end if;
 select * into x from public.multi_041_step(r,u,'claim',null,'{"index":2}');
 attempt:=x.attempt_id;
 perform public.multi_041_step(r,u,'sent',attempt);
 select * into x from public.multi_041_step(r,u,'stop');
 if x.status<>'claimed' or not x.stop_requested then raise exception 'inflight stop';end if;
 perform public.multi_041_step(r,u,'receive',attempt,'{"modelId":"third","text":"third reply"}');
 select * into x from public.multi_041_step(r,u,'finish',attempt);
 if x.status<>'completed' or x.replies->1->>'index'<>'2' then raise exception 'final reply';end if;
 if not exists(select 1 from public.multi_041_attempts where round_id=r and status='unknown' and provider_ref='upstream-test') then raise exception 'unknown receipt not retained';end if;
 if not exists(select 1 from public.multi_041_restore(u,c,b,null,21) where speaker='First' and avatar='star' and round_id=r) then raise exception 'author snapshot missing';end if;
 if not exists(select 1 from public.multi_search_memory(u,c,b,'first','archive',20) where content='remember archive event' and cardinality(source_ids)=1) then raise exception 'explicit memory provenance';end if;
 if not public.multi_041_metadata(u,c,'rename','New title',null) or not public.multi_041_metadata(u,c,'pin',null,true) then raise exception 'metadata';end if;
 if public.multi_041_metadata(u2,c,'rename','Other',null) then raise exception 'foreign metadata';end if;
 if not exists(select 1 from public.multi_041_list(u,'New title',null,null,null,null,21) where title='New title' and pinned) then raise exception 'list metadata';end if;
 if exists(select 1 from public.multi_041_list(u2,'',null,null,null,null,21)) then raise exception 'list foreign';end if;
 -- Ten thousand synthetic stored messages, no user data. Paged read walks every record.
 insert into public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,content,round_id)
 select b,c,u,i+2,'user',case when i=1 then 'rare archived keyword' else 'synthetic '||i end,r from generate_series(1,10000) i;
 pos:=null;n:=0;
 loop
  select count(*),min(sequence_no) into x.step_cursor,pos from public.multi_041_restore(u,c,b,pos,20);
  n:=n+x.step_cursor;exit when x.step_cursor=0;
 end loop;
 if n<>10003 then raise exception 'pagination %',n;end if;
 if not exists(select 1 from public.multi_search_archive(u,c,b,'rare archived keyword',50)) then raise exception 'archive retrieval';end if;
 if exists(select 1 from public.multi_041_restore(u2,c,b,null,20)) then raise exception 'foreign restore';end if;
 -- Isolated owner's pending chat: multi-delete all must fail atomically, never remove foreign.
 perform public.multi_041_create(u2,c2,b2,r2,p);
 select * into x from public.multi_041_step(r2,u2,'claim',null,'{"index":0}');
 update public.multi_rounds set updated_at=clock_timestamp()-interval '10 minutes' where id=r2;
 select * into x from public.multi_041_step(r2,u2,'status');
 if x.status<>'stopped' or x.steps->0->>'status'<>'failed' or x.reason<>'not_dispatched' then raise exception 'stale preparing';end if;
 select * into x from public.multi_041_step(r2,u2,'retry',null,'{"index":0}');
 if x.status<>'ready' then raise exception 'retry prep';end if;
 select * into x from public.multi_041_step(r2,u2,'claim',null,'{"index":0}');
 perform public.multi_041_step(r2,u2,'sent',x.attempt_id);
 update public.multi_rounds set updated_at=clock_timestamp()-interval '10 minutes' where id=r2;
 select * into x from public.multi_041_step(r2,u2,'status');
 if x.status<>'settlement_unknown' or x.steps->0->>'status'<>'unknown' then raise exception 'stale sent';end if;
 if exists(select 1 from public.multi_041_step(r2,u2,'retry',null,'{"index":0}')) then raise exception 'stale sent retry';end if;
 begin perform public.multi_041_delete(u2,null);raise exception 'unexpected delete all';
 exception when others then if sqlerrm<>'round_pending' then raise;end if;end;
 if public.multi_041_delete(u,null)<>1 then raise exception 'delete all';end if;
 if exists(select 1 from public.multi_memory_messages where chat_id=c) or exists(select 1 from public.multi_rounds where chat_id=c) or exists(select 1 from public.multi_memory_records where chat_id=c) then raise exception 'cascade incomplete';end if;
 if not exists(select 1 from public.multi_rounds where id=r2) then raise exception 'other user deleted';end if;
end $$;
rollback;
