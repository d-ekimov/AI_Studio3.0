
do $$ begin if current_database() <> 'sync_fixture' then raise exception 'fixture only';end if;end $$;
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $$
declare owner uuid:='11111111-1111-4111-8111-111111111111'; other uuid:='22222222-2222-4222-8222-222222222222'; ident uuid:='11111111-1111-4111-8111-111111111198'; value jsonb:='[{"id":"local","notes":"private notes","instructions":"custom","tasks":[{"name":"synthetic","done":true,"priority":3,"deadline":"2027-01-03"}]}]'; r jsonb;
begin
 if public.ai_sync_workspace_write_v1(owner,ident,'projects',value,false)->>'status'<>'consent_required' then raise exception 'consent not enforced';end if;
 if public.ai_sync_workspace_write_v1(owner,ident,'projects',value,true)->>'status'<>'created' then raise exception 'create failed';end if;
 if public.ai_sync_workspace_write_v1(owner,ident,'projects',value,true)->>'status'<>'replayed' then raise exception 'replay failed';end if;
 if public.ai_sync_workspace_write_v1(owner,ident,'projects','[]',true)->>'status'<>'conflict' then raise exception 'conflict failed';end if;
 r:=public.ai_sync_workspace_get_v1(owner,ident,'projects');
 if r->'payload'<>value then raise exception 'roundtrip loss';end if;
 if jsonb_array_length(public.ai_sync_workspace_list_v1(owner,'projects'))<>1 then raise exception 'list failed';end if;
 begin
  perform public.ai_sync_workspace_write_v1(other,ident,'projects',value,true);raise exception 'foreign write succeeded';exception when insufficient_privilege then null;
 end;
 begin
  update public.ai_sync_workspace_snapshots set payload='[]' where id=ident;raise exception 'mutable';exception when insufficient_privilege then null;
 end;
 perform set_config('request.jwt.claim.sub',other::text,true);
 if public.ai_sync_workspace_get_v1(other,ident,'projects')->>'status'<>'not_found' then raise exception 'foreign read';end if;
 if jsonb_array_length(public.ai_sync_workspace_list_v1(other,'projects'))<>0 then raise exception 'foreign list';end if;
 if exists(select from public.ai_sync_workspace_snapshots where id=ident) then raise exception 'RLS bypass';end if;
 for i in 1..50 loop
  r:=public.ai_sync_workspace_write_v1(other,gen_random_uuid(),'tasks','{"names":[],"done":[]}',true);
  if r->>'status'<>'created' then raise exception 'capacity failed early';end if;
 end loop;
 if public.ai_sync_workspace_write_v1(other,gen_random_uuid(),'tasks','{"names":[],"done":[]}',true)->>'status'<>'capacity' then raise exception 'capacity not enforced';end if;
 begin
  insert into public.ai_sync_workspace_snapshots(user_id,id,kind,payload) values(other,gen_random_uuid(),'tasks','{"names":[],"done":[]}');raise exception 'direct capacity bypass';exception when check_violation then null;
 end;
end $$;
rollback;
