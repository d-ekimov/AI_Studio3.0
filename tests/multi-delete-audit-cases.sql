\set ON_ERROR_STOP on
DO $g$ BEGIN IF current_database()<>'ravdic_multi_delete_audit_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable local fixture required';END IF;END $g$;
BEGIN;
DO $t$
DECLARE u uuid:='00000000-0000-0000-0000-000000000001';v uuid:='00000000-0000-0000-0000-000000000011';
 c1 uuid:='70000000-0000-4000-8000-000000000001';b1 uuid:='70000000-0000-4000-8000-000000000002';r1 uuid:='70000000-0000-4000-8000-000000000003';
 c2 uuid:='70000000-0000-4000-8000-000000000004';b2 uuid:='70000000-0000-4000-8000-000000000005';r2 uuid:='70000000-0000-4000-8000-000000000006';
 cf uuid:='70000000-0000-4000-8000-000000000007';bf uuid:='70000000-0000-4000-8000-000000000008';rf uuid:='70000000-0000-4000-8000-000000000009';
 x public.multi_rounds%ROWTYPE;att uuid;first_att uuid;second_att uuid;
 p jsonb:='{"prompt":"SYNTHETIC PRIVATE TEXT","participants":[{"modelId":"first","name":"First","avatar":"star"},{"modelId":"second","name":"Second","avatar":"robot"},{"modelId":"third","name":"Third","avatar":"model"}],"historyMode":"extended","sharePreviousRounds":true}';
BEGIN
 IF has_function_privilege('authenticated','public.multi_041_delete(uuid,uuid[])','execute') OR has_function_privilege('authenticated','ravdic_multi_delete_audit_private.retain_unknown(uuid,uuid[])','execute') OR has_table_privilege('service_role','public.ravdic_audit_log','select') THEN RAISE EXCEPTION 'Privilege boundary';END IF;
 PERFORM public.multi_041_create(u,c1,b1,r1,p);PERFORM public.multi_041_create(u,c2,b2,r2,p);PERFORM public.multi_041_create(v,cf,bf,rf,p);
 SELECT * INTO x FROM public.multi_041_step(r1,u,'claim',NULL,'{"index":0}');first_att:=x.attempt_id;
 PERFORM public.multi_041_step(r1,u,'sent',first_att);PERFORM public.multi_041_step(r1,u,'unknown',first_att,'{"reason":"model_mismatch","providerRef":"synthetic-ref-1","reportedModel":"other/first","httpStatus":200}');
 BEGIN PERFORM public.multi_041_delete(u,ARRAY[c1]);RAISE EXCEPTION 'active delete permitted';EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'round_pending' THEN RAISE;END IF;END;
 BEGIN PERFORM ravdic_multi_delete_audit_private.retain_unknown(u,ARRAY[cf]);RAISE EXCEPTION 'foreign audit permitted';EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'chat_scope' THEN RAISE;END IF;END;
 IF EXISTS(SELECT 1 FROM public.ravdic_audit_log) THEN RAISE EXCEPTION 'Premature audit';END IF;
 SELECT * INTO x FROM public.multi_041_step(r1,u,'reconcile',NULL,'{"index":0}');IF x.status<>'ready' THEN RAISE EXCEPTION 'Reconcile readiness';END IF;
 SELECT * INTO x FROM public.multi_041_step(r1,u,'stop');IF x.status<>'stopped' THEN RAISE EXCEPTION 'Safe stop';END IF;
 SELECT * INTO x FROM public.multi_041_step(r2,u,'claim',NULL,'{"index":0}');second_att:=x.attempt_id;
 PERFORM public.multi_041_step(r2,u,'sent',second_att);PERFORM public.multi_041_step(r2,u,'unknown',second_att,'{"reason":"provider_timeout_unknown"}');
 PERFORM public.multi_041_step(r2,u,'reconcile',NULL,'{"index":0}');PERFORM public.multi_041_step(r2,u,'stop');
 PERFORM public.ravdic_write_audit_event(u,'ai_studio.multi_unknown_acknowledged_for_delete','multi_round',r2::text,'success',jsonb_build_object('attempt_id',second_att,'historical_cost_unknown',true));
END $t$;
SET LOCAL ROLE service_role;
DO $t$ BEGIN
 IF public.multi_041_delete('00000000-0000-0000-0000-000000000001',ARRAY['70000000-0000-4000-8000-000000000001'::uuid,'70000000-0000-4000-8000-000000000004'::uuid])<>2 THEN RAISE EXCEPTION 'Scoped deletion';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id IN('70000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000004')) OR EXISTS(SELECT 1 FROM public.multi_041_attempts WHERE round_id IN('70000000-0000-4000-8000-000000000003','70000000-0000-4000-8000-000000000006')) THEN RAISE EXCEPTION 'Cascade incomplete';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id='70000000-0000-4000-8000-000000000007') THEN RAISE EXCEPTION 'Foreign chat removed';END IF;
 IF (SELECT count(*) FROM public.ravdic_audit_log)<>2 OR NOT EXISTS(SELECT 1 FROM public.ravdic_audit_log WHERE action_key='ai_studio.multi_unknown_preserved_on_user_delete' AND details->>'provider_ref'='synthetic-ref-1' AND details->>'historical_cost_unknown'='true' AND details->>'model_id'='first') OR EXISTS(SELECT 1 FROM public.ravdic_audit_log WHERE details::text LIKE '%PRIVATE TEXT%' OR details ? 'response' OR details ? 'prompt' OR details ? 'text') THEN RAISE EXCEPTION 'Audit minimization or dedupe';END IF;
 RAISE NOTICE 'MULTI_SAFE_DELETE_AUDIT_PASS active/foreign denied, acknowledged stop, cascade exact, unknown receipt persists, no text, duplicate audit skipped';
END $t$;
ROLLBACK;
