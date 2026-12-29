\set ON_ERROR_STOP on
DO $f$ BEGIN IF to_regnamespace('ravdic_shared_route_private') IS NOT NULL THEN RAISE EXCEPTION 'review rollback not clean';END IF;END $f$;
\ir sync-phase-d-install-fixture.sql
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR research_ready OR research_answer_ready OR temp_ready OR combined_research_ready OR project_research_ready OR canonical_project_ready) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings) THEN RAISE EXCEPTION 'default research not closed';END IF;
END $f$;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
UPDATE public.ai_chats SET title='old writer still works' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';BEGIN
 BEGIN PERFORM public.ai_shared_research_prepare_v2(a,c,gen_random_uuid(),gen_random_uuid(),1,'chatgpt','synthetic','web',true);RAISE EXCEPTION 'disabled research accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
INSERT INTO public.research_jobs(id,user_id,chat_id,status) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaadd01','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','queued');
SET ROLE service_role;
DO $f$ DECLARE j public.research_jobs;r jsonb;BEGIN
 j:=public.research_claim('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaadd01');IF j.id IS NULL OR j.status<>'running' THEN RAISE EXCEPTION 'old scheduler disabled';END IF;
 BEGIN r:=public.ai_shared_temporary_claim_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',gen_random_uuid(),repeat('a',64));IF r->>'state'<>'denied' THEN RAISE EXCEPTION 'disabled temporary route accepted';END IF;EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM public.research_calls WHERE job_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaadd01') OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.temporary_attempts) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings) THEN RAISE EXCEPTION 'unexpected dispatch or research reservation';END IF;END $f$;
SELECT 'SYNC_PHASE_D_ROLLBACK_AND_DEFAULT_DISABLED_PASS';
