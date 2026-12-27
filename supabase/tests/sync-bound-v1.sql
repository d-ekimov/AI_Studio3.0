
do $$ begin if current_database() <> 'sync_fixture' then raise exception 'fixture only';end if;end $$;
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $$
declare result jsonb; target uuid;
begin
 if public.ai_sync_capabilities_v1('11111111-1111-4111-8111-111111111111')->>'plain_chat_import'<>'true' then raise exception 'capability missing';end if;
 if public.ai_sync_capabilities_v1('22222222-2222-4222-8222-222222222222')->>'plain_chat_import'<>'false' then raise exception 'cross session capability';end if;
 begin
  perform public.ai_sync_import_bound_v1('22222222-2222-4222-8222-222222222222','11111111-1111-4111-8111-111111111115','chat','c','{"title":"bound","model":"chatgpt"}',true,false);
  raise exception 'bound write accepted wrong account';
 exception when insufficient_privilege then null;
 end;
 result:=public.ai_sync_import_bound_v1('11111111-1111-4111-8111-111111111111','11111111-1111-4111-8111-111111111115','chat','c','{"title":"bound","model":"chatgpt"}',true,false);
 if result->>'status'<>'created' then raise exception 'expected creation %',result;end if;
 target:=(result->>'id')::uuid;
 result:=public.ai_sync_import_bound_v1('11111111-1111-4111-8111-111111111111','11111111-1111-4111-8111-111111111115','message','c:0','{"chat_local_id":"c","role":"user","content":"synthetic"}',true,false);
 if result->>'status'<>'created' then raise exception 'expected message %',result;end if;
 result:=public.ai_sync_restore_chat_v1('11111111-1111-4111-8111-111111111111',target);
 if result->>'status'<>'ready' or result->'messages'<> '["synthetic"]'::jsonb or result->'source_ids'<>'["c"]'::jsonb then raise exception 'restore failed %',result;end if;
 if public.ai_sync_restore_chat_v1('11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222224')->>'status'<>'not_found' then raise exception 'foreign restoration';end if;
 if exists(select from jsonb_array_elements(public.ai_sync_list_v1('11111111-1111-4111-8111-111111111111',null)) j where j->>'id'='22222222-2222-4222-8222-222222222224') then raise exception 'foreign listing';end if;
 begin
 perform public.ai_sync_list_v1('22222222-2222-4222-8222-222222222222',null);
 raise exception 'cross session listing accepted';
 exception when insufficient_privilege then null;
 end;
end $$;
rollback;
