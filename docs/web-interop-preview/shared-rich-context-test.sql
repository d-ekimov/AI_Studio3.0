\set ON_ERROR_STOP on
\ir shared-real-storage-delete-test.sql
ALTER TABLE storage.objects ADD COLUMN metadata jsonb NOT NULL DEFAULT '{}';
ALTER TABLE public.research_sources ADD COLUMN label text,ADD COLUMN url text;
UPDATE ravdic_shared_route_private.control SET mode='draining';
INSERT INTO public.research_jobs VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab01','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',NULL,'ready');
INSERT INTO public.research_sources(id,job_id,label,url) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab02','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab01','S1','https://fixture.invalid/source');
INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab03','chat-attachments','11111111-1111-4111-8111-111111111111/chat/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab04.pdf','v3','{"size":12,"mimetype":"application/pdf"}');
UPDATE public.ai_messages SET attachments='[{"path":"11111111-1111-4111-8111-111111111111/chat/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab04.pdf","name":"fixture.pdf","size":12,"mime":"application/pdf"}]' WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' AND content='rich fixture';
UPDATE public.ai_messages SET research_job_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab01',citations='[{"source_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab02","label":"S1","url":"https://fixture.invalid/source"}]' WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' AND role='assistant';
UPDATE ravdic_shared_route_private.control SET mode='pilot';
\ir shared-rich-context-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE r jsonb;BEGIN
 r:=public.ai_shared_turn_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab05','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab06',4,'chatgpt','continue rich','medium');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'exact stored context refused: %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab05';r jsonb;BEGIN
 r:=public.ai_shared_turn_claim_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',c,rq);
 IF r->>'state'<>'admitted' OR r->>'responseLength'<>'medium' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'messages') m WHERE m->'attachments'->0->>'name'='fixture.pdf' AND m->'attachments'->0->>'mime'='application/pdf') OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'messages') m WHERE m->'citations'->0->>'label'='S1' AND m->>'research_job_id'='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab01') THEN RAISE EXCEPTION 'rich context lost';END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,(r->>'claim')::uuid,'not_dispatched');IF r->>'state'<>'cancelled' OR r->>'revision'<>'6' THEN RAISE EXCEPTION 'synthetic unused claim not settled';END IF;
END $f$;
RESET ROLE;
-- Stored reference must not turn into a foreign file request. No new prompt on refusal.
UPDATE ravdic_shared_route_private.control SET mode='draining';
UPDATE public.ai_messages SET attachments='[{"path":"22222222-2222-4222-8222-222222222222/chat/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab04.pdf","name":"fixture.pdf","size":12,"mime":"application/pdf"}]' WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' AND content='rich fixture';
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE r jsonb;BEGIN
 r:=public.ai_shared_turn_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',gen_random_uuid(),gen_random_uuid(),6,'chatgpt','foreign file','long');IF r->>'state'<>'unsupported_context' THEN RAISE EXCEPTION 'foreign history accepted: %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM public.ai_messages WHERE content='foreign file') OR (SELECT revision FROM ravdic_shared_route_private.heads WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')<>6 THEN RAISE EXCEPTION 'foreign reference partially saved';END IF;
 RAISE NOTICE 'SHARED_RICH_CONTEXT_PASS exact original attachment and research reference, model length retained, invalid foreign reference blocks before dispatch';
END $f$;
