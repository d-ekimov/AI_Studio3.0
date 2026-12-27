-- Confirm old data retained and only exact matching legacy messages attributed.
begin;
set local role service_role;
do $$
declare u uuid:='00000000-0000-0000-0000-000000000021';c uuid:='00000000-0000-0000-0000-000000000022';b uuid:='00000000-0000-0000-0000-000000000023';r uuid:='00000000-0000-0000-0000-000000000024';r2 uuid:='00000000-0000-0000-0000-000000000025';x public.multi_rounds%rowtype;
begin
 if (select count(*) from public.multi_041_restore(u,c,b,null,21))<>5 then raise exception 'legacy data loss';end if;
 if (select count(*) from public.multi_041_restore(u,c,b,null,21) where round_id=r)<>3 then raise exception 'legacy attribution 1';end if;
 if (select count(*) from public.multi_041_restore(u,c,b,null,21) where round_id=r2)<>2 then raise exception 'legacy attribution 2';end if;
 select * into x from public.multi_041_step(r2,u,'status');
 if x.status<>'settlement_unknown' or x.steps->1->>'status'<>'unknown' or x.step_cursor<>1 then raise exception 'legacy unknown recovery';end if;
 if exists(select 1 from public.multi_041_step(r2,u,'claim',null,'{"index":1}')) then raise exception 'legacy unknown replay';end if;
 select * into x from public.multi_041_step(r2,u,'reconcile',null,'{"index":1}');
 if x.status<>'completed' or jsonb_array_length(x.replies)<>1 then raise exception 'legacy explicit skip';end if;
end $$;
rollback;