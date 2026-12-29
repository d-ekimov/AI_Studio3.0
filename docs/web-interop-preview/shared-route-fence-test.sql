-- Isolated PostgreSQL only. No provider, real user, Storage service or production connection.
\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE SCHEMA auth;
CREATE SCHEMA storage;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE TABLE public.ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),title text NOT NULL,model text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.ai_messages(id uuid PRIMARY KEY,chat_id uuid NOT NULL REFERENCES public.ai_chats(id) ON DELETE CASCADE,role text NOT NULL,content text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),attachments jsonb NOT NULL DEFAULT '[]',research_job_id uuid,citations jsonb NOT NULL DEFAULT '[]');
CREATE TABLE public.ai_mobile_chat_records(user_id uuid REFERENCES auth.users(id),id text,revision bigint NOT NULL,deleted boolean NOT NULL DEFAULT false,deleting boolean NOT NULL DEFAULT false,payload jsonb,updated_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(user_id,id));
CREATE TABLE public.research_jobs(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),chat_id uuid,multi_chat_id uuid,status text NOT NULL);
CREATE TABLE storage.objects(id uuid PRIMARY KEY,bucket_id text NOT NULL,name text NOT NULL);
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_old_policy ON storage.objects FOR ALL TO authenticated USING(true) WITH CHECK(true);
GRANT USAGE ON SCHEMA storage TO authenticated,service_role;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ai_chats,public.ai_messages,public.ai_mobile_chat_records,public.research_jobs,storage.objects TO authenticated,service_role;
INSERT INTO auth.users VALUES('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
INSERT INTO public.ai_chats(id,user_id,title,model) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','initial A','synthetic'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','22222222-2222-4222-8222-222222222222','initial B','synthetic');
INSERT INTO public.ai_messages(id,chat_id,role,content) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','user','fixture A'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','user','fixture B');
INSERT INTO public.ai_mobile_chat_records(user_id,id,revision,payload) VALUES('11111111-1111-4111-8111-111111111111','local-a',1,'{}');
INSERT INTO public.research_jobs VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',NULL,'waiting'),('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3','11111111-1111-4111-8111-111111111111',NULL,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa4','waiting');
INSERT INTO storage.objects VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa5','chat-attachments','11111111-1111-4111-8111-111111111111/chat/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/a'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb5','chat-attachments','22222222-2222-4222-8222-222222222222/chat/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/b');
\ir shared-route-fence-candidate.sql
-- The fixture models the v1 SECURITY DEFINER call, not its complete production body.
CREATE FUNCTION public.fixture_old_mobile_write(p_user uuid) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path='' AS $f$
 UPDATE public.ai_mobile_chat_records SET revision=revision+1 WHERE user_id=p_user;
$f$;
REVOKE ALL ON FUNCTION public.fixture_old_mobile_write FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.fixture_old_mobile_write TO authenticated;
SET ROLE authenticated;
UPDATE public.ai_chats SET title='disabled works' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
SELECT public.fixture_old_mobile_write('11111111-1111-4111-8111-111111111111');
UPDATE storage.objects SET name=name||'1' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa5';
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT mode FROM ravdic_shared_route_private.control) <> 'disabled' OR (SELECT revision FROM public.ai_mobile_chat_records)<>2 THEN RAISE EXCEPTION 'disabled compatibility failed'; END IF;
 IF has_table_privilege('ravdic_shared_writer','public.ai_chats','INSERT') OR pg_has_role('authenticated','ravdic_shared_writer','MEMBER') OR pg_has_role('service_role','ravdic_shared_writer','MEMBER') THEN RAISE EXCEPTION 'executor unexpectedly exposed'; END IF;
END $f$;
-- Fixture-only privileged activation; production has no activated owner and no activation RPC.
INSERT INTO ravdic_shared_route_private.pilot_accounts VALUES('11111111-1111-4111-8111-111111111111');
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN UPDATE public.ai_chats SET title='bad' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'; RAISE EXCEPTION 'old chat update permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM public.ai_chats WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'; RAISE EXCEPTION 'old chat delete permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.ai_messages(id,chat_id,role,content) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa6','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','assistant','late'); RAISE EXCEPTION 'late reply permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.ai_messages SET chat_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1'; RAISE EXCEPTION 'cross-boundary move permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.fixture_old_mobile_write('11111111-1111-4111-8111-111111111111'); RAISE EXCEPTION 'old security definer permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.research_jobs SET status='done' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2'; RAISE EXCEPTION 'old research writer allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO storage.objects VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa7','chat-attachments','11111111-1111-4111-8111-111111111111/chat/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/late'); RAISE EXCEPTION 'late storage allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 DELETE FROM storage.objects WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa5'; IF FOUND THEN RAISE EXCEPTION 'old storage delete allowed'; END IF;
 UPDATE storage.objects SET name=name||'2' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa5'; IF FOUND THEN RAISE EXCEPTION 'old storage update allowed'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa5') THEN RAISE EXCEPTION 'read denied'; END IF;
 UPDATE public.ai_chats SET title='unrelated works' WHERE id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'; IF NOT FOUND THEN RAISE EXCEPTION 'other owner blocked'; END IF;
 UPDATE public.research_jobs SET status='done' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3'; IF NOT FOUND THEN RAISE EXCEPTION 'multi blocked'; END IF;
 DELETE FROM storage.objects WHERE id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb5'; IF NOT FOUND THEN RAISE EXCEPTION 'other file blocked'; END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ BEGIN
 BEGIN UPDATE public.ai_chats SET title='bad service' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'; RAISE EXCEPTION 'service role table bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 -- Explicitly prove service_role Storage BYPASSRLS is *not* protected by these policies.
 UPDATE storage.objects SET name=name||'service' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa5';
 IF NOT FOUND THEN RAISE EXCEPTION 'expected service role bypass demonstration missing'; END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT title FROM public.ai_chats WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>'disabled works' OR (SELECT revision FROM public.ai_mobile_chat_records)<>2 OR (SELECT count(*) FROM public.ai_messages)<>2 THEN RAISE EXCEPTION 'isolated data changed'; END IF;
 RAISE NOTICE 'SHARED_REAL_ROUTE_FENCE_PASS disabled compatibility, legacy web/mobile/research refusal, authenticated storage protection, other owner unaffected; service-role Storage bypass remains blocked for activation';
END $f$;
