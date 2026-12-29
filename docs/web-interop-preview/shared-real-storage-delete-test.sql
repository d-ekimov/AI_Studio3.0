\set ON_ERROR_STOP on
\ir shared-canonical-gateway-test.sql
CREATE TABLE storage.buckets(id text PRIMARY KEY,public boolean NOT NULL,versioning_status text NOT NULL);
INSERT INTO storage.buckets VALUES('chat-attachments',false,'DISABLED');
ALTER TABLE storage.objects ADD COLUMN version text,ADD COLUMN archived_at timestamptz,ADD COLUMN is_versioned boolean NOT NULL DEFAULT false,ADD COLUMN is_delete_marker boolean NOT NULL DEFAULT false;
CREATE TABLE public.multi_ai_messages(id uuid PRIMARY KEY,research_job_id uuid REFERENCES public.research_jobs(id));
ALTER TABLE public.research_jobs ADD FOREIGN KEY(chat_id) REFERENCES public.ai_chats(id) ON DELETE CASCADE;
ALTER TABLE public.ai_messages ADD FOREIGN KEY(research_job_id) REFERENCES public.research_jobs(id);
CREATE TABLE public.research_calls(id uuid PRIMARY KEY,job_id uuid REFERENCES public.research_jobs(id) ON DELETE SET NULL,user_id uuid NOT NULL,step_key text NOT NULL,result jsonb,usage jsonb,actual numeric,status text NOT NULL);
CREATE TABLE public.research_sources(id uuid PRIMARY KEY,job_id uuid NOT NULL REFERENCES public.research_jobs(id) ON DELETE CASCADE);
CREATE TABLE public.research_events(id uuid PRIMARY KEY,job_id uuid NOT NULL REFERENCES public.research_jobs(id) ON DELETE CASCADE);
ALTER TABLE public.research_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.research_calls ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.research_calls TO service_role;
\ir shared-real-storage-delete-candidate.sql
SELECT set_config('fixture.delete_chat',current_setting('fixture.other_chat'),false);
UPDATE ravdic_shared_route_private.control SET mode='draining';
INSERT INTO public.research_jobs VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91','11111111-1111-4111-8111-111111111111',current_setting('fixture.delete_chat')::uuid,NULL,'ready');
INSERT INTO public.research_calls VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa92','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91','11111111-1111-4111-8111-111111111111','private-key','{"answer":"private result"}','{"private":"usage"}',2,'succeeded');
INSERT INTO public.research_sources VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa93','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91');
INSERT INTO public.research_events VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa94','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91');
UPDATE public.ai_messages SET attachments=jsonb_build_array(jsonb_build_object('path','11111111-1111-4111-8111-111111111111/chat/'||current_setting('fixture.delete_chat')||'/a.pdf')),research_job_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91' WHERE chat_id=current_setting('fixture.delete_chat')::uuid;
INSERT INTO storage.objects(id,bucket_id,name,version) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa95','chat-attachments','11111111-1111-4111-8111-111111111111/chat/'||current_setting('fixture.delete_chat')||'/a.pdf','v1'),('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa96','chat-attachments','11111111-1111-4111-8111-111111111111/chat/'||current_setting('fixture.delete_chat')||'/orphan.pdf','v2'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb95','chat-attachments','22222222-2222-4222-8222-222222222222/chat/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/keep.pdf','v1');
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:=current_setting('fixture.delete_chat')::uuid;BEGIN
 BEGIN PERFORM public.ai_shared_delete_prepare_v2(a,c,gen_random_uuid(),5,true);RAISE EXCEPTION 'disabled deletion allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET delete_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:=current_setting('fixture.delete_chat')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_delete_prepare_v2(a,c,gen_random_uuid(),5,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'missing consent allowed';END IF;
 r:=public.ai_shared_delete_prepare_v2(a,c,gen_random_uuid(),4,true);IF r->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale delete allowed';END IF;
 r:=public.ai_shared_delete_prepare_v2(a,c,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa97',5,true);IF r->>'state'<>'deleting' OR r->>'objects'<>'2' OR r->>'revision'<>'6' THEN RAISE EXCEPTION 'prepare failed: %',r;END IF;
 PERFORM set_config('fixture.delete_ticket',r->>'ticket',false);
 r:=public.ai_shared_chat_envelope_v3(a,c,5);IF r->>'state'<>'deleting' OR r?'envelope' THEN RAISE EXCEPTION 'deleting chat exposure';END IF;
 BEGIN PERFORM public.ai_shared_delete_finalize_v2(a,current_setting('fixture.delete_ticket')::uuid);RAISE EXCEPTION 'client finalizer allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';t uuid:=current_setting('fixture.delete_ticket')::uuid;r jsonb;BEGIN
 r:=public.ai_shared_delete_plan_v2(a,t);IF jsonb_array_length(r->'paths')<>2 OR r->'paths'->0->>'state'<>'present' THEN RAISE EXCEPTION 'exact plan missing';END IF;
 r:=public.ai_shared_delete_ack_v2(a,t,r->'paths'->0->>'path',true);IF r->>'state'<>'not_verified' THEN RAISE EXCEPTION 'metadata not checked';END IF;
 r:=public.ai_shared_delete_finalize_v2(a,t);IF r->>'state'<>'attachments_remaining' THEN RAISE EXCEPTION 'premature finalizer';END IF;
 BEGIN UPDATE public.research_calls SET result='{"late":"bad"}' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa92';RAISE EXCEPTION 'old research writer allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
-- Fixture-only stand-in for independently verified Storage API removal (never SQL-delete real storage).
DELETE FROM storage.objects WHERE id IN('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa95','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa96');
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';t uuid:=current_setting('fixture.delete_ticket')::uuid;r jsonb;p jsonb;BEGIN
 r:=public.ai_shared_delete_plan_v2(a,t);FOR p IN SELECT value FROM jsonb_array_elements(r->'paths') LOOP
  IF p->>'state'<>'absent' THEN RAISE EXCEPTION 'lost Storage ack not recognized';END IF;
  r:=public.ai_shared_delete_ack_v2(a,t,p->>'path',true);IF r->>'state'<>'gone' THEN RAISE EXCEPTION 'ack refused';END IF;
 END LOOP;
 r:=public.ai_shared_delete_finalize_v2(a,t);IF r->>'state'<>'deleted' OR r->>'revision'<>'7' THEN RAISE EXCEPTION 'finalize failed: %',r;END IF;
 r:=public.ai_shared_delete_finalize_v2(a,t);IF r->>'state'<>'deleted' OR r->>'revision'<>'7' THEN RAISE EXCEPTION 'delete replay failed';END IF;
 BEGIN UPDATE public.research_calls SET result='{"late":"bad"}' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa92';RAISE EXCEPTION 'retired result restored';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM public.ai_chats WHERE id=current_setting('fixture.delete_chat')::uuid) OR EXISTS(SELECT 1 FROM public.ai_messages WHERE chat_id=current_setting('fixture.delete_chat')::uuid) OR EXISTS(SELECT 1 FROM public.research_jobs WHERE chat_id=current_setting('fixture.delete_chat')::uuid) OR EXISTS(SELECT 1 FROM public.research_sources) OR EXISTS(SELECT 1 FROM public.research_events) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.delete_objects) THEN RAISE EXCEPTION 'content retained';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.research_calls WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa92' AND job_id IS NULL AND result IS NULL AND usage IS NULL AND actual=2 AND step_key='deleted-history') OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb95') THEN RAISE EXCEPTION 'accounting or foreign object changed';END IF;
 IF NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.heads WHERE chat_id=current_setting('fixture.delete_chat')::uuid AND state='deleted' AND revision=7) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.retired_requests WHERE chat_id=current_setting('fixture.delete_chat')::uuid) THEN RAISE EXCEPTION 'replay tombstone missing';END IF;
 RAISE NOTICE 'SHARED_REAL_STORAGE_DELETE_PASS exact confirmed paths, orphan inventory, lost acknowledgement, physical rows and research payload erased, accounting and foreign object retained';
END $f$;
