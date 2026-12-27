-- This test BEFORE draft reproduces suspected gap on the mirrored schema only.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
insert into public.ai_tasks(user_id,project_id,title)
values(auth.uid(),'22222222-2222-4222-8222-222222222223','synthetic cross-owner link');
do $$begin
  if not exists(select 1 from public.ai_tasks where title='synthetic cross-owner link') then
    raise exception 'baseline reproduction did not insert';
  end if;
end$$;
rollback;
\echo 'PASS baseline: task RLS alone permits foreign project linkage in synthetic fixture'
