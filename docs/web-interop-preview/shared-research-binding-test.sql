\set ON_ERROR_STOP on
\ir shared-upload-ticket-test.sql
-- Extend disposable table shape for the existing repository's actual research routines.
ALTER TABLE public.research_jobs ALTER COLUMN id SET DEFAULT gen_random_uuid(),ALTER COLUMN status SET DEFAULT 'queued',ADD COLUMN request_id uuid NOT NULL DEFAULT gen_random_uuid(),ADD COLUMN query text NOT NULL DEFAULT 'fixture',ADD COLUMN mode text NOT NULL DEFAULT 'web',ADD COLUMN budget integer NOT NULL DEFAULT 2,ADD COLUMN spent integer NOT NULL DEFAULT 0,ADD COLUMN work jsonb NOT NULL DEFAULT '{}',ADD COLUMN phase text NOT NULL DEFAULT 'plan',ADD COLUMN analysis text,ADD COLUMN error text,ADD COLUMN lease_until timestamptz,ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),ADD UNIQUE(user_id,request_id);
ALTER TABLE public.research_calls ALTER COLUMN id SET DEFAULT gen_random_uuid(),ALTER COLUMN status SET DEFAULT 'requested',ADD COLUMN reserved integer NOT NULL DEFAULT 0,ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),ADD COLUMN finished_at timestamptz,ADD UNIQUE(job_id,step_key);
ALTER TABLE public.research_sources ALTER COLUMN id SET DEFAULT gen_random_uuid(),ADD COLUMN title text,ADD COLUMN content text,ADD COLUMN published_at text,ADD COLUMN fetched_at timestamptz;
ALTER TABLE public.research_events ALTER COLUMN id SET DEFAULT gen_random_uuid(),ADD COLUMN message text;
CREATE TABLE public.multi_ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL);
create function public.research_create(p_user uuid,p_chat uuid,p_kind text,p_request uuid,p_query text,p_mode text)
returns public.research_jobs language plpgsql security definer set search_path='' as $$
declare j public.research_jobs; b integer;
begin
 if p_mode not in ('web','deep') or p_kind not in ('chat','multi') or length(trim(p_query)) not between 1 and 500 then raise exception 'Invalid research request';end if;
 if (p_kind='chat' and not exists(select 1 from public.ai_chats where id=p_chat and user_id=p_user)) or
    (p_kind='multi' and not exists(select 1 from public.multi_ai_chats where id=p_chat and user_id=p_user)) then raise exception 'Conversation not owned';end if;
 perform pg_advisory_xact_lock(hashtextextended('research_global_monthly_budget',0));
 select * into j from public.research_jobs where user_id=p_user and request_id=p_request;
 if found then
  if j.query<>trim(p_query) or j.mode<>p_mode or coalesce(j.chat_id,j.multi_chat_id)<>p_chat then raise exception 'Request ID already used';end if;
  return j;
 end if;
 b:=case when p_mode='deep' then 12 else 2 end;
 if (select coalesce(sum(reserved),0) from public.research_calls where step_key='reservation' and created_at>=date_trunc('month',now() at time zone 'UTC') at time zone 'UTC')+b>800 then raise exception 'Monthly search budget exhausted';end if;
 if (select count(*) from public.research_calls where step_key='reservation' and user_id=p_user and created_at>now()-interval '1 day')>=20 or
    (p_mode='deep' and (select count(*) from public.research_calls where step_key='reservation' and reserved=12 and user_id=p_user and created_at>now()-interval '1 day')>=3) then raise exception 'Daily research limit exhausted';end if;
 if exists(select 1 from public.research_jobs where user_id=p_user and status in ('queued','running')) then raise exception 'Another research is running';end if;
 insert into public.research_jobs(user_id,chat_id,multi_chat_id,request_id,query,mode,budget)
 values(p_user,case when p_kind='chat' then p_chat end,case when p_kind='multi' then p_chat end,p_request,trim(p_query),p_mode,b) returning * into j;
 insert into public.research_calls(job_id,user_id,step_key,reserved,status,finished_at)values(j.id,p_user,'reservation',b,'succeeded',now());
 insert into public.research_events(job_id,message)values(j.id,'Задача создана; поисковый бюджет зарезервирован.');return j;
end $$;
create function public.research_claim(p_job uuid default null) returns public.research_jobs
language plpgsql security definer set search_path='' as $$
declare j public.research_jobs;
begin
 select * into j from public.research_jobs where (p_job is null or id=p_job) and status in ('queued','running')
  and (lease_until is null or lease_until<now()) order by created_at for update skip locked limit 1;
 if not found then return null;end if;
 if exists(select 1 from public.research_calls where job_id=j.id and status='requested')then
  update public.research_jobs set status='unknown',error='Предыдущий платный шаг не завершился. Автоповтор отключён.',lease_until=null,updated_at=now() where id=j.id;
  update public.research_calls set status='unknown' where job_id=j.id and status='requested';return null;
 end if;
 update public.research_jobs set status='running',lease_until=now()+interval '120 seconds',updated_at=now() where id=j.id returning * into j;
 return j;
end $$;
create function public.research_begin_call(p_job uuid,p_step text,p_credits integer) returns uuid
language plpgsql security definer set search_path='' as $$
declare j public.research_jobs; result uuid;
begin
 select * into j from public.research_jobs where id=p_job for update;
 if not found or j.status<>'running' or j.lease_until<now() or p_credits not between 0 and 2 or j.spent+p_credits>j.budget then raise exception 'Research call denied or budget exhausted';end if;
 insert into public.research_calls(job_id,user_id,step_key,reserved)values(p_job,j.user_id,p_step,p_credits)returning id into result;
 update public.research_jobs set spent=spent+p_credits where id=p_job;return result;
end $$;
create function public.research_finish_step(p_job uuid,p_call uuid,p_work jsonb,p_phase text,p_message text,p_sources jsonb default '[]',p_analysis text default null,p_actual numeric default null)
returns void language plpgsql security definer set search_path='' as $$
declare j public.research_jobs;s jsonb;
begin
 select * into j from public.research_jobs where id=p_job for update;
 if not found or j.status<>'running' then raise exception 'Research is no longer running';end if;
 if p_call is not null then
  update public.research_calls set status='succeeded',finished_at=now(),actual=p_actual where id=p_call and job_id=p_job and status='requested';
  if not found then raise exception 'Call has already been settled';end if;
  if p_actual is not null and p_actual>(select reserved from public.research_calls where id=p_call) then
   update public.research_jobs set status='failed',error='Поисковый API превысил зарезервированную стоимость; новые вызовы остановлены.',lease_until=null where id=p_job;return;
  end if;
 end if;
 for s in select value from jsonb_array_elements(p_sources)loop
  insert into public.research_sources(job_id,label,url,title,content,published_at,fetched_at)
  values(p_job,s->>'label',s->>'url',s->>'title',s->>'content',s->>'published_at',(s->>'fetched_at')::timestamptz);
 end loop;
 update public.research_jobs set work=p_work,phase=p_phase,analysis=coalesce(p_analysis,analysis),
  status=case when p_phase='ready' then 'ready' else 'queued' end,lease_until=null,updated_at=now() where id=p_job;
 insert into public.research_events(job_id,message)values(p_job,left(p_message,500));
end $$;
create function public.research_answer_claim(p_job uuid,p_request uuid,p_model text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare j public.research_jobs;c public.research_calls;k text;
begin
 select * into j from public.research_jobs where id=p_job for update;
 if not found or j.status<>'ready' or p_model not in ('chatgpt','deepseek','gemini') then raise exception 'Materials not ready';end if;
 k:='answer:'||p_model||':'||p_request::text;
 select * into c from public.research_calls where job_id=p_job and step_key=k;
 if found then return to_jsonb(c)||jsonb_build_object('claimed',false);end if;
 if (select count(*) from public.research_calls where job_id=p_job and step_key like 'answer:%')>=5 then raise exception 'Answer limit exhausted';end if;
 insert into public.research_calls(job_id,user_id,step_key,reserved)values(p_job,j.user_id,k,0)returning * into c;
 return to_jsonb(c)||jsonb_build_object('claimed',true);
end $$;
REVOKE ALL ON FUNCTION public.research_create(uuid,uuid,text,uuid,text,text),public.research_claim(uuid),public.research_begin_call(uuid,text,integer),public.research_finish_step(uuid,uuid,jsonb,text,text,jsonb,text,numeric),public.research_answer_claim(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.research_create(uuid,uuid,text,uuid,text,text),public.research_claim(uuid),public.research_begin_call(uuid,text,integer),public.research_finish_step(uuid,uuid,jsonb,text,text,jsonb,text,numeric),public.research_answer_claim(uuid,uuid,text) TO service_role;
\ir shared-research-binding-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','research fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture create';END IF;
 BEGIN PERFORM public.ai_shared_research_prepare_v2(a,c,gen_random_uuid(),gen_random_uuid(),1,'chatgpt','fixture query','web',true);RAISE EXCEPTION 'disabled research allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET research_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac02';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac03';r jsonb;BEGIN
 r:=public.ai_shared_research_prepare_v2(a,c,rq,m,1,'chatgpt','fixture query','web',false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent bypass';END IF;
 r:=public.ai_shared_research_prepare_v2(a,c,rq,m,1,'chatgpt','fixture query','web',true);IF r->>'state'<>'research_pending' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'prepare research failed: %',r;END IF;
 r:=public.ai_shared_research_prepare_v2(a,c,rq,m,1,'chatgpt','fixture query','web',true);IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'prepare replay failed';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac02';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;j public.research_jobs;
BEGIN
 BEGIN j:=public.research_create(a,c,'chat',gen_random_uuid(),'unbound old query','web');RAISE EXCEPTION 'unbound old research allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'early answer claim admitted';END IF;
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);IF r->>'state'<>'queued' THEN RAISE EXCEPTION 'start failed: %',r;END IF;PERFORM set_config('fixture.research_job',r->>'researchId',false);
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);IF r->>'researchId'<>current_setting('fixture.research_job') THEN RAISE EXCEPTION 'research duplicate';END IF;
 j:=public.research_claim(current_setting('fixture.research_job')::uuid);IF j.status<>'running' THEN RAISE EXCEPTION 'worker claim failed';END IF;
 PERFORM set_config('fixture.search_receipt',public.research_begin_call(j.id,'search:0',1)::text,false);
 PERFORM public.research_finish_step(j.id,current_setting('fixture.search_receipt')::uuid,'{}','ready','fixture ready','[{"label":"S1","url":"https://fixture.invalid","title":"fixture","content":"synthetic source","published_at":null,"fetched_at":"2026-12-29T12:00:00Z"}]',NULL,1);
 BEGIN PERFORM public.research_answer_claim(j.id,rq,'chatgpt');RAISE EXCEPTION 'legacy answer claim allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_research_mark_ready_v2(a,s,'aal2',c,rq);IF r->>'state'<>'research_answer_pending' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'ready binding failed: %',r;END IF;
 r:=public.ai_shared_turn_claim_v2(a,s,'aal2',c,rq);IF r->>'state'<>'research_answer_pending' THEN RAISE EXCEPTION 'plain provider allowed for research';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM public.research_calls WHERE job_id=current_setting('fixture.research_job')::uuid AND step_key='reservation')<>1 OR NOT EXISTS(SELECT 1 FROM public.research_calls WHERE id=current_setting('fixture.search_receipt')::uuid AND status='succeeded' AND actual=1) OR NOT EXISTS(SELECT 1 FROM public.ai_messages WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac03' AND research_job_id=current_setting('fixture.research_job')::uuid) THEN RAISE EXCEPTION 'research receipt or binding lost';END IF;
 RAISE NOTICE 'SHARED_RESEARCH_BINDING_PASS exact owner and prompt, one existing reservation, worker claim/finish, legacy plain answer blocked';
END $f$;
-- Separate synthetic ready legacy chat demonstrates generic reservation accounting survives deletion.
UPDATE ravdic_shared_route_private.control SET mode='draining';
INSERT INTO public.ai_chats(id,user_id,title,model) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac04','11111111-1111-4111-8111-111111111111','delete budget fixture','chatgpt');
INSERT INTO public.research_jobs(id,user_id,chat_id,request_id,query,mode,status,budget) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac05','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac04',gen_random_uuid(),'old fixture','web','ready',2);
INSERT INTO public.research_calls(id,job_id,user_id,step_key,reserved,status,result,usage) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac06','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac05','11111111-1111-4111-8111-111111111111','reservation',2,'succeeded','{"private":"fixture"}','{"private":"fixture"}');
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE r jsonb;BEGIN
 r:=public.ai_shared_delete_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac04',gen_random_uuid(),1,true);IF r->>'state'<>'deleting' THEN RAISE EXCEPTION 'budget fixture delete prepare';END IF;PERFORM set_config('fixture.budget_delete',r->>'ticket',false);
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE r jsonb;BEGIN r:=public.ai_shared_delete_finalize_v2('11111111-1111-4111-8111-111111111111',current_setting('fixture.budget_delete')::uuid);IF r->>'state'<>'deleted' THEN RAISE EXCEPTION 'budget fixture delete failed';END IF;END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.research_calls WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaac06' AND job_id IS NULL AND result IS NULL AND usage IS NULL AND step_key='reservation' AND reserved=2) THEN RAISE EXCEPTION 'monthly/daily reservation marker erased';END IF;
 RAISE NOTICE 'SHARED_DELETED_RESEARCH_BUDGET_PASS generic reservation marker retained without old query/result/usage';
END $f$;
