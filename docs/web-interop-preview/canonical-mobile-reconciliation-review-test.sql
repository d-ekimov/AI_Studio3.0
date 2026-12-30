\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_phase_c_fixture' THEN RAISE EXCEPTION 'FIXTURE ONLY';END IF;END $guard$;
BEGIN;
\ir canonical-mobile-reconciliation-review.sql
-- Explicit synthetic owner (3); different user (2) is not eligible.
UPDATE auth.users SET email_confirmed_at=now() WHERE id='33333333-3333-4333-8333-333333333333';
INSERT INTO auth.sessions VALUES('cccccccc-cccc-4ccc-8ccc-cccccccccc81','33333333-3333-4333-8333-333333333333',NULL,now()+interval '1 hour','aal1');
INSERT INTO ravdic_legacy_envelope_private.pilot_accounts VALUES('33333333-3333-4333-8333-333333333333');
INSERT INTO ravdic_shared_route_private.pilot_accounts VALUES('33333333-3333-4333-8333-333333333333');
UPDATE ravdic_shared_route_private.control SET mode='pilot',metadata_ready=true,turn_ready=true;
INSERT INTO public.ai_projects(id,user_id,name) VALUES('cccccccc-cccc-4ccc-8ccc-cccccccccc01','33333333-3333-4333-8333-333333333333','same project');
INSERT INTO public.ai_tasks(id,user_id,title) VALUES('cccccccc-cccc-4ccc-8ccc-cccccccccc02','33333333-3333-4333-8333-333333333333','existing mobile');
INSERT INTO public.ai_mobile_workspace_records(user_id,kind,revision,mutation_id,payload)
 VALUES('33333333-3333-4333-8333-333333333333','projects',1,gen_random_uuid(),'[{"id":"cccccccc-cccc-4ccc-8ccc-cccccccccc01","name":"same project","description":"","notes":"","instructions":"","archived":false,"tasks":[{"name":"same","done":false,"priority":1,"deadline":null},{"name":"same","done":true,"priority":2,"deadline":null}]}]');
DO $f$
BEGIN
 IF has_function_privilege('authenticated','public.ai_shared_workspace_reconciliation_review_v2(uuid,uuid,text,boolean,text)','EXECUTE') OR has_function_privilege('anon','public.ai_shared_workspace_reconciliation_review_v2(uuid,uuid,text,boolean,text)','EXECUTE') THEN RAISE EXCEPTION 'review exposed';END IF;
END $f$;
SET ROLE service_role;
DO $t$
DECLARE a uuid:='33333333-3333-4333-8333-333333333333';s uuid:='cccccccc-cccc-4ccc-8ccc-cccccccccc81';r jsonb;
BEGIN
 r:=public.ai_shared_workspace_reconciliation_review_v2(a,s,'aal1',false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'missing consent';END IF;
 BEGIN PERFORM public.ai_shared_workspace_reconciliation_review_v2('22222222-2222-4222-8222-222222222222',s,'aal1',true);RAISE EXCEPTION 'wrong owner allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_reconciliation_review_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal1',true);RAISE EXCEPTION 'wrong session allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_workspace_reconciliation_review_v2(a,s,'aal1',true);
 IF r->>'state'<>'legacy_mobile_review_required' OR (r->>'sourceCount')::int<>2 OR (r->>'mobilePersonalTasks')::int<>2 OR (r->>'mobileProjectTasks')::int<>2 OR (r->>'ownExactProjectIds')::int<>1 OR (r->>'webProjects')::int<>1 OR (r->>'webTasks')::int<>1 OR (r->>'automaticImport')::boolean OR (r->>'enrollmentAllowed')::boolean OR (r->>'taskIdentityInferred')::boolean OR r::text LIKE '%existing mobile%' OR r::text LIKE '%same project%' THEN RAISE EXCEPTION 'review result invalid %',r;END IF;
 PERFORM set_config('fixture.review_digest',r->>'reviewDigest',false);
 IF public.ai_shared_workspace_reconciliation_review_v2(a,s,'aal1',true,r->>'reviewDigest') IS DISTINCT FROM r THEN RAISE EXCEPTION 'exact digest unstable';END IF;
END $t$;
RESET ROLE;
-- Unrelated account writes do not invalidate this receipt.
UPDATE public.ai_tasks SET title='unrelated edited' WHERE user_id='22222222-2222-4222-8222-222222222222';
SET ROLE service_role;
DO $t$ BEGIN IF public.ai_shared_workspace_reconciliation_review_v2('33333333-3333-4333-8333-333333333333','cccccccc-cccc-4ccc-8ccc-cccccccccc81','aal1',true,current_setting('fixture.review_digest'))->>'state'<>'legacy_mobile_review_required' THEN RAISE EXCEPTION 'foreign data leaked into review';END IF;END $t$;
RESET ROLE;
-- Actual prior v1 writer changes source, so stale review cannot be accepted.
SELECT set_config('fixture.requester','33333333-3333-4333-8333-333333333333',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $t$ BEGIN IF public.ai_mobile_workspace_write_v1('33333333-3333-4333-8333-333333333333','tasks',2,gen_random_uuid(),'{"names":["existing mobile","another task","same"],"done":[]}')->>'status'<>'saved' THEN RAISE EXCEPTION 'v1 fixture write failed';END IF;END $t$;
RESET ROLE;
SET ROLE service_role;
DO $t$ BEGIN IF public.ai_shared_workspace_reconciliation_review_v2('33333333-3333-4333-8333-333333333333','cccccccc-cccc-4ccc-8ccc-cccccccccc81','aal1',true,current_setting('fixture.review_digest'))->>'state'<>'review_stale' THEN RAISE EXCEPTION 'v1 drift not detected';END IF;PERFORM set_config('fixture.review_digest',public.ai_shared_workspace_reconciliation_review_v2('33333333-3333-4333-8333-333333333333','cccccccc-cccc-4ccc-8ccc-cccccccccc81','aal1',true)->>'reviewDigest',false);END $t$;
RESET ROLE;
UPDATE public.ai_projects SET notes='changed' WHERE user_id='33333333-3333-4333-8333-333333333333';
SET ROLE service_role;
DO $t$ BEGIN IF public.ai_shared_workspace_reconciliation_review_v2('33333333-3333-4333-8333-333333333333','cccccccc-cccc-4ccc-8ccc-cccccccccc81','aal1',true,current_setting('fixture.review_digest'))->>'state'<>'review_stale' THEN RAISE EXCEPTION 'canonical drift not detected';END IF;END $t$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET workspace_ready=true;
SET ROLE service_role;
DO $t$ BEGIN IF public.ai_shared_workspace_enroll_v2('33333333-3333-4333-8333-333333333333','cccccccc-cccc-4ccc-8ccc-cccccccccc81','aal1',true)->>'state'<>'legacy_mobile_review_required' THEN RAISE EXCEPTION 'review incorrectly enrolled';END IF;END $t$;
RESET ROLE;
DO $t$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_heads) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_import_map) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_receipts) OR (SELECT count(*) FROM public.ai_mobile_workspace_records WHERE user_id='33333333-3333-4333-8333-333333333333')<>2 OR (SELECT count(*) FROM public.ai_projects WHERE user_id='33333333-3333-4333-8333-333333333333')<>1 OR (SELECT count(*) FROM public.ai_tasks WHERE user_id='33333333-3333-4333-8333-333333333333')<>1 THEN RAISE EXCEPTION 'review altered data';END IF;END $t$;
ROLLBACK;
DO $g$ BEGIN IF to_regprocedure('public.ai_shared_workspace_reconciliation_review_v2(uuid,uuid,text,boolean,text)') IS NOT NULL OR EXISTS(SELECT FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR workspace_ready) THEN RAISE EXCEPTION 'review rollback not clean';END IF;END $g$;
SELECT 'CANONICAL_MOBILE_RECONCILIATION_OWNER_SCOPE_DRIFT_ROLLBACK_PASS';
