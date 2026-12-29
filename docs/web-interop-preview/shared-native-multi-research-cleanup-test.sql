\set ON_ERROR_STOP on
\ir shared-native-multi-grounded-receipts-test.sql
-- Exact ordinary retention fence and minimal missing ordinary relation; no live data.
CREATE TABLE public.ai_messages(id uuid PRIMARY KEY,research_job_id uuid REFERENCES public.research_jobs(id));
CREATE TABLE ravdic_shared_route_private.retired_research_calls(user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,call_id uuid PRIMARY KEY);
ALTER TABLE ravdic_shared_route_private.retired_research_calls ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.retired_research_calls FROM PUBLIC,anon,authenticated,service_role;
\i /tmp/ravdic-native-research-retirement-fence.sql
REVOKE ALL ON FUNCTION ravdic_shared_route_private.assert_research_call_write(uuid,uuid),ravdic_shared_route_private.fence_research_call() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_research_call_write(uuid,uuid),ravdic_shared_route_private.fence_research_call() TO service_role;
\ir shared-native-multi-research-cleanup-candidate.sql
CREATE TEMP TABLE fixture_native_retained_ledger AS SELECT id,user_id,step_key,reserved,status,actual,created_at,finished_at FROM public.research_calls WHERE job_id=current_setting('fixture.native_research_job')::uuid;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';x jsonb;BEGIN
 BEGIN PERFORM public.multi_041_delete(a,ARRAY[c]);RAISE EXCEPTION 'direct native research delete';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.multi_041_research_cancel_v2(a,s,'aal2',r,false);IF x->>'state'<>'consent_required' THEN RAISE EXCEPTION 'cancel consent bypass';END IF;
 BEGIN PERFORM public.multi_041_research_cancel_v2(a,gen_random_uuid(),'aal2',r,true);RAISE EXCEPTION 'wrong session cancel';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_cleanup_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050',NULL,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab080','chat',true);
 IF x->>'state'<>'deleting' THEN RAISE EXCEPTION 'completed research prepare %',x;END IF;
 PERFORM set_config('fixture.native_completed_cleanup',x->>'ticket',false);
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';t uuid:=current_setting('fixture.native_completed_cleanup')::uuid;x jsonb;BEGIN
 x:=public.multi_041_cleanup_plan_v2(a,t);IF x->>'state'<>'deleting' OR x->'paths'<>'[]'::jsonb THEN RAISE EXCEPTION 'completed research plan %',x;END IF;
 x:=public.multi_041_cleanup_finalize_v2(a,t);IF x->>'state'<>'deleted' THEN RAISE EXCEPTION 'completed research deletion %',x;END IF;
 x:=public.multi_041_cleanup_finalize_v2(a,t);IF x->>'state'<>'deleted' THEN RAISE EXCEPTION 'delete replay not idempotent';END IF;
 BEGIN UPDATE public.research_calls SET result='{"late":"must not persist"}' WHERE id=current_setting('fixture.native_grounded_first')::uuid;RAISE EXCEPTION 'retired receipt mutated';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ DECLARE j uuid:=current_setting('fixture.native_research_job')::uuid;BEGIN
 IF EXISTS(SELECT 1 FROM public.research_jobs WHERE id=j) OR EXISTS(SELECT 1 FROM public.research_sources WHERE job_id=j) OR EXISTS(SELECT 1 FROM public.research_events WHERE job_id=j) OR EXISTS(SELECT 1 FROM public.multi_memory_messages WHERE chat_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050') OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_answer_attempts WHERE job_id=j) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_research_bindings WHERE job_id=j) THEN RAISE EXCEPTION 'completed native research content retained';END IF;
 IF EXISTS(SELECT 1 FROM fixture_native_retained_ledger old LEFT JOIN public.research_calls c ON c.id=old.id LEFT JOIN ravdic_shared_route_private.retired_research_calls retired ON retired.call_id=c.id AND retired.user_id=old.user_id WHERE c.id IS NULL OR retired.call_id IS NULL OR c.user_id<>old.user_id OR c.job_id IS NOT NULL OR c.result IS NOT NULL OR c.usage IS NOT NULL OR c.reserved<>old.reserved OR c.status<>old.status OR c.actual IS DISTINCT FROM old.actual OR c.created_at<>old.created_at OR c.finished_at IS DISTINCT FROM old.finished_at OR c.step_key<>CASE WHEN old.step_key='reservation' THEN 'reservation' ELSE 'deleted-history' END) THEN RAISE EXCEPTION 'retained ledger mismatch';END IF;
END $f$;
-- Native file + research with an already-started paid step. No Storage removal
-- until the paid step is confirmed, search cancelled and round stopped.
UPDATE ravdic_shared_route_private.control SET native_multi_research_answers_ready=true;
UPDATE public.multi_rounds SET step_cursor=0,steps='[{"index":0,"modelId":"gpt-6-sol","status":"waiting"},{"index":1,"modelId":"gemini-3-7-flash","status":"waiting"}]' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab055';
SET ROLE service_role;
DO $f$ DECLARE j public.research_jobs;receipt uuid;job uuid:=current_setting('fixture.native_file_research_job')::uuid;BEGIN
 j:=public.research_claim(job);IF j.id<>job THEN RAISE EXCEPTION 'file research worker not claimed';END IF;
 receipt:=public.research_begin_call(job,'search:0',2);PERFORM set_config('fixture.native_file_pending_call',receipt::text,false);
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_cleanup_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab053',NULL,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab081','chat',true);
 IF x->>'state'<>'research_pending' OR x?'ticket' THEN RAISE EXCEPTION 'pending research exposed deletion %',x;END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab055';job uuid:=current_setting('fixture.native_file_research_job')::uuid;x jsonb;BEGIN
 x:=public.multi_041_research_cancel_v2(a,s,'aal2',r,true);
 IF x->>'state'<>'cancellation_pending' OR x->>'roundStatus'<>'stopped' THEN RAISE EXCEPTION 'pending cancellation %',x;END IF;
 BEGIN PERFORM public.research_begin_call(job,'search:1',2);RAISE EXCEPTION 'new paid step after stop';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM public.research_finish_step(job,current_setting('fixture.native_file_pending_call')::uuid,'{}','extract','fixture prior receipt settled','[]',NULL,2);
 x:=public.multi_041_research_cancel_v2(a,s,'aal2',r,true);
 IF x->>'state'<>'stopped' OR x->>'researchStatus'<>'cancelled' THEN RAISE EXCEPTION 'confirmed cancellation failed %',x;END IF;
 x:=public.multi_041_research_status_v2(a,s,'aal2',r);
 IF x->>'researchCancelRequested'<>'true' OR x->>'researchStatus'<>'cancelled' THEN RAISE EXCEPTION 'cancel status lost';END IF;
 BEGIN PERFORM public.multi_041_step(r,a,'resume',NULL,'{"index":0}');RAISE EXCEPTION 'cancelled research resumed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM storage.objects WHERE name=current_setting('fixture.native_research_file_path')) THEN RAISE EXCEPTION 'file prematurely removed';END IF;
 BEGIN UPDATE public.research_jobs SET status='ready' WHERE id=current_setting('fixture.native_file_research_job')::uuid;RAISE EXCEPTION 'late worker undid cancellation';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
SET ROLE authenticated;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_cleanup_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab053',NULL,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab081','chat',true);
 IF x->>'state'<>'deleting' THEN RAISE EXCEPTION 'settled file research prepare %',x;END IF;
 PERFORM set_config('fixture.native_file_cleanup',x->>'ticket',false);
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';t uuid:=current_setting('fixture.native_file_cleanup')::uuid;x jsonb;BEGIN
 x:=public.multi_041_cleanup_plan_v2(a,t);IF x->'paths'->0->>'path'<>current_setting('fixture.native_research_file_path') OR x->'paths'->0->>'state'<>'present' THEN RAISE EXCEPTION 'exact file plan %',x;END IF;
 x:=public.multi_041_cleanup_finalize_v2(a,t);IF x->>'state'<>'deleting' THEN RAISE EXCEPTION 'unconfirmed file absence admitted';END IF;
END $f$;
RESET ROLE;
DELETE FROM storage.objects WHERE name=current_setting('fixture.native_research_file_path');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';t uuid:=current_setting('fixture.native_file_cleanup')::uuid;x jsonb;BEGIN
 x:=public.multi_041_cleanup_ack_v2(a,t,current_setting('fixture.native_research_file_path'),true);IF x->>'state'<>'gone' THEN RAISE EXCEPTION 'file ack %',x;END IF;
 x:=public.multi_041_cleanup_finalize_v2(a,t);IF x->>'state'<>'deleted' THEN RAISE EXCEPTION 'file research finalize %',x;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM public.research_jobs WHERE id=current_setting('fixture.native_file_research_job')::uuid) OR EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab053') OR NOT EXISTS(SELECT 1 FROM public.research_calls c JOIN ravdic_shared_route_private.retired_research_calls t ON t.call_id=c.id WHERE c.id=current_setting('fixture.native_file_pending_call')::uuid AND c.job_id IS NULL AND c.status='succeeded' AND c.reserved=2 AND c.actual=2 AND c.step_key='deleted-history') OR NOT EXISTS(SELECT 1 FROM public.multi_ai_messages WHERE id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01' AND content='keep foreign') THEN RAISE EXCEPTION 'file research deletion or retained credit mismatch';END IF;
 RAISE NOTICE 'SHARED_NATIVE_RESEARCH_CLEANUP_PASS exact cancelled search/settled receipts before Storage removal, no late worker, content and files removed, private billing retained, foreign history untouched';
END $f$;
