-- Disposable fixture simulating already-deployed v14 data. No production data.
set role service_role;
do $$
declare u uuid:='00000000-0000-0000-0000-000000000021'; c uuid:='00000000-0000-0000-0000-000000000022'; b uuid:='00000000-0000-0000-0000-000000000023'; r uuid:='00000000-0000-0000-0000-000000000024'; r2 uuid:='00000000-0000-0000-0000-000000000025'; a uuid; p jsonb:='{"prompt":"legacy original","participants":[{"modelId":"first","name":"First"},{"modelId":"second","name":"Second"}],"historyMode":"standard","sharePreviousRounds":true}';
begin
 perform public.multi_create_owner_round(u,c,b,r,p);
 a:=public.multi_claim(r,u,0);perform public.multi_finish(r,u,a,'{"modelId":"first","text":"old answer 1"}');
 a:=public.multi_claim(r,u,1);perform public.multi_finish(r,u,a,'{"modelId":"second","text":"old answer 2"}');
 update public.multi_rounds set updated_at=clock_timestamp()-interval '5 seconds' where id=r;
 perform public.multi_create_owner_round(u,c,b,r2,p||'{"prompt":"legacy unknown"}');
 a:=public.multi_claim(r2,u,0);perform public.multi_finish(r2,u,a,'{"modelId":"first","text":"old answer 3"}');
 a:=public.multi_claim(r2,u,1);perform public.multi_fail(r2,u,a);
end $$;
reset role;