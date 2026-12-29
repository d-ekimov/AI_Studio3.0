\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE SCHEMA auth;CREATE TABLE auth.users(id uuid PRIMARY KEY);
INSERT INTO auth.users VALUES('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
CREATE SCHEMA ravdic_shared_route_private;CREATE TABLE ravdic_shared_route_private.control(singleton boolean PRIMARY KEY);INSERT INTO ravdic_shared_route_private.control VALUES(true);
CREATE TABLE public.ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL);
CREATE TABLE public.multi_ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL);
CREATE TABLE public.multi_memory_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL);
CREATE TABLE public.multi_memory_branches(id uuid PRIMARY KEY,chat_id uuid NOT NULL,user_id uuid NOT NULL);
CREATE TABLE public.multi_rounds(id uuid PRIMARY KEY,user_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,status text NOT NULL,plan jsonb NOT NULL);
CREATE TABLE public.multi_memory_messages(id uuid PRIMARY KEY,role text NOT NULL);
CREATE TABLE public.research_jobs(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL,chat_id uuid REFERENCES public.ai_chats(id) ON DELETE CASCADE,multi_chat_id uuid REFERENCES public.multi_ai_chats(id) ON DELETE CASCADE,request_id uuid NOT NULL,query text NOT NULL,mode text NOT NULL,budget integer NOT NULL,status text NOT NULL DEFAULT 'queued',CONSTRAINT research_jobs_check1 CHECK(num_nonnulls(chat_id,multi_chat_id)=1),UNIQUE(user_id,request_id));
CREATE TABLE public.research_calls(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),job_id uuid REFERENCES public.research_jobs(id) ON DELETE SET NULL,user_id uuid NOT NULL,step_key text NOT NULL,reserved integer NOT NULL,status text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),finished_at timestamptz,UNIQUE(job_id,step_key));
CREATE TABLE public.research_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),job_id uuid REFERENCES public.research_jobs(id) ON DELETE CASCADE,message text);
\ir shared-native-multi-research-schema-candidate.sql
\i /tmp/ravdic-native-research-create.sql
REVOKE ALL ON FUNCTION public.research_create(uuid,uuid,text,uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.research_create(uuid,uuid,text,uuid,text,text) TO service_role;
INSERT INTO public.ai_chats VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab040','11111111-1111-4111-8111-111111111111');
INSERT INTO public.multi_memory_chats VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab041','11111111-1111-4111-8111-111111111111');
INSERT INTO public.multi_memory_branches VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab042','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab041','11111111-1111-4111-8111-111111111111');
INSERT INTO public.multi_rounds VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab043','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab041','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab042','ready','{"researchMode":"web","prompt":"fixture question"}');
INSERT INTO ravdic_shared_route_private.native_multi_research_bindings(user_id,chat_id,branch_id,round_id,request_id,query_digest,mode) VALUES('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab041','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab042','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab043','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab044',sha256(convert_to('fixture question','UTF8')),'web');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab043';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab044';BEGIN
 BEGIN PERFORM public.research_create(a,r,'native_multi',rq,'fixture question','web');RAISE EXCEPTION 'disabled native research allowed';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Conversation not owned' THEN RAISE;END IF;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET native_multi_research_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab043';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab044';j public.research_jobs;k public.research_jobs;BEGIN
 BEGIN PERFORM public.research_create(a,r,'native_multi',rq,'different query','web');RAISE EXCEPTION 'changed query allowed';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Conversation not owned' THEN RAISE;END IF;END;
 j:=public.research_create(a,r,'native_multi',rq,'fixture question','web');IF j.native_multi_round_id<>r OR j.chat_id IS NOT NULL OR j.multi_chat_id IS NOT NULL OR j.budget<>2 THEN RAISE EXCEPTION 'native job scope or real budget mismatch';END IF;
 k:=public.research_create(a,r,'native_multi',rq,'fixture question','web');IF j.id<>k.id THEN RAISE EXCEPTION 'duplicate native research';END IF;
 BEGIN PERFORM public.research_create(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab040','chat',rq,'fixture question','web');RAISE EXCEPTION 'native job replayed as old chat';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Request ID already used' THEN RAISE;END IF;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF (SELECT count(*) FROM public.research_jobs)<>1 OR (SELECT count(*) FROM public.research_calls WHERE step_key='reservation' AND reserved=2)<>1 OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings b JOIN public.research_jobs j ON j.id=b.job_id AND j.native_multi_round_id=b.round_id) OR EXISTS(SELECT 1 FROM public.multi_ai_chats) THEN RAISE EXCEPTION 'native budget/binding or fake legacy header';END IF;
 RAISE NOTICE 'SHARED_NATIVE_RESEARCH_SCHEMA_PASS real existing reservation function, new exact native round FK, disabled gate, one job/budget, no old-kind replay or fake header';
END $f$;
