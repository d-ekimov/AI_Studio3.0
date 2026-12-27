begin;
set local role service_role;
do $$
declare
 u uuid:='00000000-0000-0000-0000-000000000001';
 c uuid:='00000000-0000-0000-0000-000000000002';
 b uuid:='00000000-0000-0000-0000-000000000003';
 r uuid:='00000000-0000-0000-0000-000000000004';
 a uuid;
 n integer;
 p jsonb:='{"prompt":"unique archive event","participants":[{"modelId":"first"},{"modelId":"second"}],"historyMode":"standard","sharePreviousRounds":true}';
begin
 perform public.multi_create_owner_round(u,c,b,r,p);
 a:=public.multi_claim(r,u,0);
 if a is null then raise exception 'claim failed'; end if;
 if public.multi_claim(r,u,0) is not null then raise exception 'duplicate claim'; end if;
 perform public.multi_finish(r,u,a,'{"modelId":"first","text":"first reply"}');
 a:=public.multi_claim(r,u,1);
 if a is null then raise exception 'second claim failed'; end if;
 perform public.multi_finish(r,u,a,'{"modelId":"second","text":"second reply"}');
 if not exists(select 1 from public.multi_rounds where id=r and status='completed' and jsonb_array_length(replies)=2) then raise exception 'round incomplete'; end if;
 select count(*) into n from public.multi_restore_messages(u,c,b,null,20);
 if n<>3 then raise exception 'history count %',n; end if;
 if exists(select 1 from public.multi_restore_messages(gen_random_uuid(),c,b,null,20)) then raise exception 'cross-owner history leak'; end if;
 if not exists(select 1 from public.multi_search_archive(u,c,b,'unique archive event',50)) then raise exception 'archive recall failed'; end if;
end $$;
rollback;
