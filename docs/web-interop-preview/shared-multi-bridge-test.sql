\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $f$ SELECT nullif(current_setting('fixture.requester',true),'')::uuid $f$;
GRANT USAGE ON SCHEMA auth TO authenticated;
INSERT INTO auth.users VALUES('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
CREATE SCHEMA ravdic_legacy_envelope_private;
CREATE FUNCTION ravdic_legacy_envelope_private.assert_owner(p_expected uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN IF p_expected IS DISTINCT FROM auth.uid() OR current_setting('fixture.valid_session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'denied' USING ERRCODE='42501';END IF;RETURN p_expected;END $f$;
CREATE SCHEMA ravdic_shared_route_private;
CREATE TABLE ravdic_shared_route_private.control(singleton boolean PRIMARY KEY,mode text NOT NULL);
INSERT INTO ravdic_shared_route_private.control VALUES(true,'pilot');
CREATE TABLE ravdic_shared_route_private.pilot_accounts(user_id uuid PRIMARY KEY);
INSERT INTO ravdic_shared_route_private.pilot_accounts VALUES('11111111-1111-4111-8111-111111111111');
GRANT USAGE ON SCHEMA ravdic_shared_route_private TO authenticated,service_role;
CREATE TABLE public.multi_ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),title text NOT NULL,selected_models text[] NOT NULL,sequential_mode boolean NOT NULL,created_at timestamptz NOT NULL,updated_at timestamptz NOT NULL);
CREATE TABLE public.research_jobs(id uuid PRIMARY KEY,multi_chat_id uuid REFERENCES public.multi_ai_chats(id) ON DELETE CASCADE);
CREATE TABLE public.multi_ai_messages(id uuid PRIMARY KEY,chat_id uuid NOT NULL REFERENCES public.multi_ai_chats(id) ON DELETE CASCADE,role text NOT NULL,model_key text,speaker text NOT NULL,content text NOT NULL,created_at timestamptz NOT NULL,attachments jsonb NOT NULL DEFAULT '[]',research_job_id uuid REFERENCES public.research_jobs(id),citations jsonb NOT NULL DEFAULT '[]');
CREATE TABLE public.multi_memory_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),created_at timestamptz NOT NULL DEFAULT now(),title text,pinned boolean NOT NULL DEFAULT false,UNIQUE(id,user_id));
CREATE TABLE public.multi_memory_branches(id uuid PRIMARY KEY,chat_id uuid NOT NULL,user_id uuid NOT NULL,FOREIGN KEY(chat_id,user_id) REFERENCES public.multi_memory_chats(id,user_id) ON DELETE CASCADE,UNIQUE(id,chat_id,user_id));
CREATE TABLE public.multi_memory_messages(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),branch_id uuid NOT NULL,chat_id uuid NOT NULL,user_id uuid NOT NULL,sequence_no bigint NOT NULL,role text NOT NULL,participant_id text,content text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),round_id uuid,speaker text,avatar text,FOREIGN KEY(branch_id,chat_id,user_id) REFERENCES public.multi_memory_branches(id,chat_id,user_id) ON DELETE CASCADE,UNIQUE(branch_id,sequence_no));
CREATE TABLE public.multi_rounds(id uuid PRIMARY KEY,user_id uuid NOT NULL,chat_id uuid NOT NULL REFERENCES public.multi_memory_chats(id) ON DELETE CASCADE,branch_id uuid NOT NULL REFERENCES public.multi_memory_branches(id) ON DELETE CASCADE,plan jsonb NOT NULL,status text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT,INSERT,UPDATE,DELETE ON public.multi_ai_chats,public.multi_ai_messages TO authenticated;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.multi_memory_chats,public.multi_memory_branches,public.multi_memory_messages,public.multi_rounds TO service_role;
ALTER TABLE public.multi_ai_chats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.multi_ai_messages ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_old_chat ON public.multi_ai_chats FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY fixture_old_message ON public.multi_ai_messages FOR ALL TO authenticated USING(EXISTS(SELECT 1 FROM public.multi_ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid())) WITH CHECK(EXISTS(SELECT 1 FROM public.multi_ai_chats c WHERE c.id=chat_id AND c.user_id=auth.uid()));
INSERT INTO public.multi_ai_chats VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','legacy fixture',ARRAY['chatgpt','deepseek'],true,'2026-01-01','2026-01-02'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11','11111111-1111-4111-8111-111111111111','rich fixture',ARRAY['chatgpt','gemini'],true,'2026-01-01','2026-01-02'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','22222222-2222-4222-8222-222222222222','foreign legacy',ARRAY['chatgpt','gemini'],true,'2026-01-01','2026-01-02');
INSERT INTO public.multi_ai_messages(id,chat_id,role,model_key,speaker,content,created_at,attachments) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','user',NULL,'User','first legacy','2026-01-01','[]'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','assistant','chatgpt','Speaker A','exact response A','2026-01-02','[]'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','assistant','deepseek','Speaker B','exact response B','2026-01-02','[]'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa12','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11','user',NULL,'User','rich fixture','2026-01-01','[{"path":"fixture"}]'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','user',NULL,'Other','keep foreign','2026-01-01','[]');
\ir shared-multi-bridge-candidate.sql
\ir shared-multi-bridge-read-candidate.sql
REVOKE ALL ON FUNCTION public.multi_041_list(uuid,text,timestamptz,uuid,uuid,boolean,integer),public.multi_041_restore(uuid,uuid,uuid,bigint,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.multi_041_list(uuid,text,timestamptz,uuid,uuid,boolean,integer),public.multi_041_restore(uuid,uuid,uuid,bigint,integer) TO service_role;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN PERFORM public.ai_shared_multi_bridge_bind_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true);RAISE EXCEPTION 'disabled bridge';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET multi_bridge_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';r jsonb;BEGIN
 r:=public.ai_shared_multi_bridge_bind_v2(a,c,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent';END IF;
 r:=public.ai_shared_multi_bridge_bind_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true);IF r->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign bind';END IF;
 r:=public.ai_shared_multi_bridge_bind_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11',true);IF r->>'state'<>'unsupported_content' THEN RAISE EXCEPTION 'rich stripped';END IF;
 r:=public.ai_shared_multi_bridge_bind_v2(a,c,true);IF r->>'state'<>'active' OR r->>'legacyCount'<>'3' THEN RAISE EXCEPTION 'bind failed: %',r;END IF;
 PERFORM set_config('fixture.multi_branch',r->>'branchId',false);
 r:=public.ai_shared_multi_bridge_bind_v2(a,c,true);IF r->>'branchId'<>current_setting('fixture.multi_branch') THEN RAISE EXCEPTION 'duplicate map';END IF;
 BEGIN UPDATE public.multi_ai_chats SET title='old writer' WHERE id=c;RAISE EXCEPTION 'legacy write permitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN INSERT INTO public.multi_ai_messages(id,chat_id,role,speaker,content,created_at) VALUES(gen_random_uuid(),c,'user','old','late',now());RAISE EXCEPTION 'legacy append permitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_shared_rows_v2(a,c,current_setting('fixture.multi_branch')::uuid);RAISE EXCEPTION 'user service RPC allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF (SELECT count(*) FROM public.multi_memory_messages)<>0 OR (SELECT count(*) FROM public.multi_ai_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>3 THEN RAISE EXCEPTION 'physical messages copied';END IF;END $f$;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';b uuid:=current_setting('fixture.multi_branch')::uuid;seq bigint;p jsonb;BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.multi_041_list(a,'exact response',NULL,NULL,NULL,NULL,20) WHERE chat_id=c AND round_id IS NULL AND participant_count=2) THEN RAISE EXCEPTION 'legacy-only branch not listed';END IF;
 IF (SELECT count(*) FROM public.multi_041_restore(a,c,b,NULL,20))<>3 OR NOT EXISTS(SELECT 1 FROM public.multi_041_restore(a,c,b,NULL,20) WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02' AND sequence_no=1 AND participant_id='gpt-6-sol' AND speaker='Speaker A' AND content='exact response A') THEN RAISE EXCEPTION 'legacy payload changed';END IF;
 IF EXISTS(SELECT 1 FROM public.multi_shared_rows_v2('22222222-2222-4222-8222-222222222222',c,b)) THEN RAISE EXCEPTION 'foreign rows exposed';END IF;
 -- Synthetic native create uses the patched source offset and prior snapshot.
 SELECT coalesce(max(sequence_no),-1)+1 INTO seq FROM public.multi_shared_rows_v2(a,c,b);
 SELECT participants INTO p FROM public.multi_shared_bridge_info_v2(a,c,b);
 IF seq<>3 THEN RAISE EXCEPTION 'native offset';END IF;
 INSERT INTO public.multi_rounds VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa20',a,c,b,jsonb_build_object('participants',p,'prompt','new round','historyMode','standard','sharePreviousRounds',true),'completed',now());
 INSERT INTO public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,content,round_id)VALUES(b,c,a,seq,'user','new round','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa20');
 IF (SELECT count(*) FROM public.multi_041_restore(a,c,b,NULL,20))<>4 OR (SELECT count(*) FROM public.multi_041_restore(a,c,b,3,20))<>3 THEN RAISE EXCEPTION 'combined history or cursor mismatch';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_041_list(a,'',NULL,NULL,NULL,NULL,20) WHERE chat_id=c AND round_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa20') THEN RAISE EXCEPTION 'native latest round missing';END IF;
 PERFORM public.multi_shared_delete_legacy_v2(a,ARRAY[c]);DELETE FROM public.multi_memory_chats WHERE id=c AND user_id=a;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN INSERT INTO public.multi_ai_chats VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','resurrection',ARRAY['chatgpt','gemini'],true,now(),now());RAISE EXCEPTION 'deleted chat returned';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM public.multi_ai_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') OR EXISTS(SELECT 1 FROM public.multi_memory_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') OR NOT EXISTS(SELECT 1 FROM public.multi_ai_messages WHERE content='keep foreign') THEN RAISE EXCEPTION 'delete/foreign';END IF;
 RAISE NOTICE 'SHARED_MULTI_BRIDGE_PASS exact original legacy rows, one native history, correct new sequence, no rich stripping, both sources deleted, no resurrection';
END $f$;
