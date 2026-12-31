\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_phase_c_fixture' OR current_user<>'fixture_root' THEN RAISE EXCEPTION 'fixture only';END IF;END $guard$;
BEGIN;
-- Initially installed gate remains disabled; no enrollment or allowlist.
DO $t$ BEGIN IF NOT EXISTS(SELECT FROM ravdic_workspace_pilot_private.control WHERE mode='disabled') OR EXISTS(SELECT FROM ravdic_workspace_pilot_private.pilot_accounts) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads) THEN RAISE EXCEPTION 'default gate open';END IF;END $t$;
UPDATE ravdic_workspace_pilot_private.control SET mode='pilot';
INSERT INTO ravdic_workspace_pilot_private.pilot_accounts(user_id,expires_at,enrollment_allowed) VALUES
 ('11111111-1111-4111-8111-111111111111',now()+interval '1 hour',false),
 ('22222222-2222-4222-8222-222222222222',now()+interval '1 hour',false),
 ('33333333-3333-4333-8333-333333333333',now()+interval '1 hour',true);
SELECT set_config('fixture.requester','22222222-2222-4222-8222-222222222222',false),set_config('fixture.session','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb81',false),set_config('fixture.aal','aal1',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $t$ BEGIN
 BEGIN PERFORM public.ai_shared_workspace_capability_v2('22222222-2222-4222-8222-222222222222'); RAISE EXCEPTION 'no product access allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
INSERT INTO public.ravdic_user_products VALUES('22222222-2222-4222-8222-222222222222','ai_studio','early_access',NULL);
SET ROLE authenticated;
DO $t$ DECLARE a uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_capability_v2(a);IF r->>'enabled'<>'false' OR r->>'sealed'<>'false' THEN RAISE EXCEPTION 'implicit enrollment';END IF;
 BEGIN PERFORM public.ai_shared_workspace_read_v2(a);RAISE EXCEPTION 'unenrolled read';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_capability_v2('33333333-3333-4333-8333-333333333333');RAISE EXCEPTION 'cross-owner allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_enroll_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb81','aal1',true);RAISE EXCEPTION 'client enrollment allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
RESET ROLE;
SET ROLE service_role;
DO $t$ DECLARE a uuid:='22222222-2222-4222-8222-222222222222';s uuid:='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb81';BEGIN
 IF public.ai_shared_workspace_enroll_v2(a,s,'aal1',true)->>'state'<>'not_enabled' THEN RAISE EXCEPTION 'allowlist silently enrolls';END IF;
 BEGIN PERFORM public.ai_shared_workspace_enroll_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal1',true);RAISE EXCEPTION 'cross-session allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_enroll_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb83','aal1',true);RAISE EXCEPTION 'expired session allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF public.ai_shared_workspace_enroll_v2('33333333-3333-4333-8333-333333333333','cccccccc-cccc-4ccc-8ccc-cccccccccc81','aal1',true)->>'state'<>'legacy_mobile_review_required' THEN RAISE EXCEPTION 'legacy source not blocked';END IF;
END $t$;
RESET ROLE;
-- MFA guard independent of legacy chat records and global shared history.
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.session','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81',false),set_config('fixture.aal','aal1',false);
SET ROLE authenticated;
DO $t$ BEGIN
 BEGIN PERFORM public.ai_shared_workspace_capability_v2('11111111-1111-4111-8111-111111111111');RAISE EXCEPTION 'MFA bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $t$;
SELECT set_config('fixture.aal','aal2',false);
DO $t$ BEGIN IF public.ai_shared_workspace_capability_v2('11111111-1111-4111-8111-111111111111')->>'sealed'<>'false' THEN RAISE EXCEPTION 'MFA owner capability unexpected';END IF;END $t$;
RESET ROLE;
-- Explicit synthetic enrollment authorization separate from allowlist.
UPDATE ravdic_workspace_pilot_private.pilot_accounts SET enrollment_allowed=true WHERE user_id='22222222-2222-4222-8222-222222222222';
SET ROLE service_role;
DO $t$ DECLARE a uuid:='22222222-2222-4222-8222-222222222222';s uuid:='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb81';BEGIN
 IF public.ai_shared_workspace_enroll_v2(a,s,'aal1',false)->>'state'<>'not_enabled' THEN RAISE EXCEPTION 'confirmation bypass';END IF;
 IF public.ai_shared_workspace_enroll_v2(a,s,'aal1',true)->>'state'<>'enrolled' THEN RAISE EXCEPTION 'explicit enrollment failed';END IF;
END $t$;
RESET ROLE;
SELECT set_config('fixture.requester','22222222-2222-4222-8222-222222222222',false),set_config('fixture.session','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb81',false),set_config('fixture.aal','aal1',false);
SET ROLE authenticated;
DO $t$ DECLARE a uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_capability_v2(a);IF r->>'enabled'<>'true' OR r->>'sealed'<>'true' THEN RAISE EXCEPTION 'workspace-only capability failed';END IF;
 r:=public.ai_shared_workspace_read_v2(a);IF r->>'state'<>'ready' OR r->>'revision'<>'0' THEN RAISE EXCEPTION 'workspace-only read failed';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,0,gen_random_uuid(),'{"action":"task_create","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd01","patch":{"title":"synthetic cross-device task","done":false,"priority":2}}');IF r->>'state'<>'saved' OR r->>'revision'<>'1' THEN RAISE EXCEPTION 'workspace-only task write failed %',r;END IF;
 BEGIN PERFORM public.ai_shared_workspace_import_v2(a,1,gen_random_uuid(),gen_random_uuid(),'tasks','{"names":[],"done":[]}',repeat('0',64),true);RAISE EXCEPTION 'import permitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF public.ai_mobile_workspace_read_v1(a,'tasks')->>'status'<>'shared_workspace_v2_required' OR public.ai_mobile_workspace_write_v1(a,'tasks',0,gen_random_uuid(),'{"names":["stale"],"done":[]}')->>'status'<>'shared_workspace_v2_required' THEN RAISE EXCEPTION 'old workspace fence failed';END IF;
 BEGIN UPDATE public.ai_projects SET name='stale writer' WHERE user_id=a;RAISE EXCEPTION 'old project writer allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 -- All unrelated new routes remain off.
 BEGIN PERFORM public.ai_shared_chat_list_v2(a);RAISE EXCEPTION 'canonical chat opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_turn_prepare_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',gen_random_uuid(),gen_random_uuid(),1,'chatgpt','synthetic','medium');RAISE EXCEPTION 'turn opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_upload_prepare_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',gen_random_uuid(),1,'[]');RAISE EXCEPTION 'upload opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_delete_prepare_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',gen_random_uuid(),1,true);RAISE EXCEPTION 'delete opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 UPDATE public.ai_chats SET title='legacy chat still writable' WHERE user_id=a;
END $t$;
-- Second owner device, same data; stale CAS and delete tombstone.
SELECT set_config('fixture.session','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb82',false);
DO $t$ DECLARE a uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_read_v2(a);IF NOT EXISTS(SELECT FROM jsonb_array_elements(r->'payload'->'tasks') t WHERE t->>'id'='dddddddd-dddd-4ddd-8ddd-dddddddddd01' AND t->>'title'='synthetic cross-device task') THEN RAISE EXCEPTION 'second session mismatch';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,0,gen_random_uuid(),'{"action":"task_delete","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd01","confirmed":true}');IF r->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale CAS accepted';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,1,gen_random_uuid(),'{"action":"task_delete","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd01","confirmed":true}');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'task deletion failed';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,2,gen_random_uuid(),'{"action":"task_create","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd01","patch":{"title":"resurrection"}}');IF r->>'state'<>'gone' THEN RAISE EXCEPTION 'tombstone ignored';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN IF (SELECT count(*) FROM ravdic_shared_route_private.workspace_heads)<>1 OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT FROM ravdic_shared_route_private.upload_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.delete_tickets) OR NOT EXISTS(SELECT FROM public.ai_chats WHERE title='legacy chat still writable') THEN RAISE EXCEPTION 'other route or enrollment changed';END IF;END $t$;
-- Explicit synthetic post-write preservation: retain a project and linked task alongside the old task tombstone.
SET ROLE authenticated;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_apply_v2(a,2,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee03','{"action":"project_create","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd02","patch":{"name":"retained project","notes":"pause fixture"}}');
 IF r->>'state' IS DISTINCT FROM 'saved' OR r->>'revision' IS DISTINCT FROM '3' THEN RAISE EXCEPTION 'retained project create failed %',r;END IF;
 r:=public.ai_shared_workspace_apply_v2(a,3,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee04','{"action":"task_create","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd03","patch":{"title":"retained task","projectId":"dddddddd-dddd-4ddd-8ddd-dddddddddd02","priority":2}}');
 IF r->>'state' IS DISTINCT FROM 'saved' OR r->>'revision' IS DISTINCT FROM '4' THEN RAISE EXCEPTION 'retained task create failed %',r;END IF;
 r:=public.ai_shared_workspace_read_v2(a);
 IF r->>'revision' IS DISTINCT FROM '4' OR NOT EXISTS(SELECT FROM jsonb_array_elements(r->'payload'->'projects') x WHERE x->>'id'='dddddddd-dddd-4ddd-8ddd-dddddddddd02' AND x->>'name'='retained project') OR NOT EXISTS(SELECT FROM jsonb_array_elements(r->'payload'->'tasks') x WHERE x->>'id'='dddddddd-dddd-4ddd-8ddd-dddddddddd03' AND x->>'projectId'='dddddddd-dddd-4ddd-8ddd-dddddddddd02' AND x->>'title'='retained task') THEN RAISE EXCEPTION 'retained entity identity mismatch';END IF;
 PERFORM set_config('fixture.workspace_preserved_read',r::text,true);
 r:=public.ai_shared_workspace_receipt_v2(a,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee04');
 IF r->>'state' IS DISTINCT FROM 'replayed' OR r->>'appliedRevision' IS DISTINCT FROM '4' THEN RAISE EXCEPTION 'retained receipt missing';END IF;
 PERFORM set_config('fixture.workspace_preserved_receipt',r::text,true);
END $pause$;
RESET ROLE;
DO $pause$ DECLARE s jsonb;BEGIN
 SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id) FROM ravdic_shared_route_private.workspace_heads x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.mutation_id) FROM ravdic_shared_route_private.workspace_receipts x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.entity_kind,x.entity_id) FROM ravdic_shared_route_private.workspace_tombstones x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_projects x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_tasks x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.kind) FROM public.ai_mobile_workspace_records x)
 ) INTO s;
 PERFORM set_config('fixture.workspace_preserved_rows',s::text,true);
END $pause$;
-- Prevent implicit enrollment on reauthorization.
UPDATE ravdic_workspace_pilot_private.pilot_accounts SET enrollment_allowed=false WHERE user_id='22222222-2222-4222-8222-222222222222';
-- Real gate semantics, isolated fixture data only. No fallback or automatic reopen.
UPDATE public.ravdic_user_products SET access_status='blocked' WHERE user_id='22222222-2222-4222-8222-222222222222' AND product_key='ai_studio';
SET ROLE authenticated;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';BEGIN
 BEGIN PERFORM public.ai_shared_workspace_read_v2(a);RAISE EXCEPTION 'paused read allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_apply_v2(a,4,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee05','{"action":"task_patch","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd03","patch":{"title":"paused write"}}');RAISE EXCEPTION 'paused write allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_receipt_v2(a,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee04');RAISE EXCEPTION 'paused receipt allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF public.ai_mobile_workspace_read_v1(a,'tasks')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' OR public.ai_mobile_workspace_write_v1(a,'tasks',0,gen_random_uuid(),'{"names":["stale"],"done":[]}')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' THEN RAISE EXCEPTION 'pause opened legacy mobile source';END IF;
 BEGIN UPDATE public.ai_projects SET name='pause legacy writer' WHERE user_id=a AND id='dddddddd-dddd-4ddd-8ddd-dddddddddd02';RAISE EXCEPTION 'pause opened legacy project writer';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN UPDATE public.ai_tasks SET title='pause legacy writer' WHERE user_id=a AND id='dddddddd-dddd-4ddd-8ddd-dddddddddd03';RAISE EXCEPTION 'pause opened legacy task writer';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 UPDATE public.ai_chats SET title='legacy chat still writable' WHERE user_id=a;
END $pause$;
RESET ROLE;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';s jsonb;BEGIN
 SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id) FROM ravdic_shared_route_private.workspace_heads x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.mutation_id) FROM ravdic_shared_route_private.workspace_receipts x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.entity_kind,x.entity_id) FROM ravdic_shared_route_private.workspace_tombstones x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_projects x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_tasks x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.kind) FROM public.ai_mobile_workspace_records x)
 ) INTO s;
 IF s IS DISTINCT FROM current_setting('fixture.workspace_preserved_rows')::jsonb THEN RAISE EXCEPTION 'paused canonical data or legacy source changed';END IF;
 IF NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads WHERE user_id=a AND revision=4) OR NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id=a AND entity_kind='task' AND entity_id='dddddddd-dddd-4ddd-8ddd-dddddddddd01' AND deleted_revision=2)
 OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_map) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT FROM ravdic_shared_route_private.upload_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.delete_tickets) THEN RAISE EXCEPTION 'pause state drift';END IF;
END $pause$;

UPDATE public.ravdic_user_products SET access_status='early_access' WHERE user_id='22222222-2222-4222-8222-222222222222' AND product_key='ai_studio';
SET ROLE authenticated;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_read_v2(a);
 IF r IS DISTINCT FROM current_setting('fixture.workspace_preserved_read')::jsonb THEN RAISE EXCEPTION 'same IDs/revision/payload did not return';END IF;
 r:=public.ai_shared_workspace_receipt_v2(a,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee04');
 IF r IS DISTINCT FROM current_setting('fixture.workspace_preserved_receipt')::jsonb THEN RAISE EXCEPTION 'receipt changed during pause';END IF;
 IF public.ai_mobile_workspace_read_v1(a,'tasks')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' OR public.ai_mobile_workspace_write_v1(a,'tasks',0,gen_random_uuid(),'{"names":["stale"],"done":[]}')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' THEN RAISE EXCEPTION 'reopen lost old mobile fence';END IF;
 BEGIN PERFORM public.ai_shared_workspace_import_v2(a,4,gen_random_uuid(),gen_random_uuid(),'tasks','{"names":[],"done":[]}',repeat('0',64),true);RAISE EXCEPTION 'reopen allowed import';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $pause$;
RESET ROLE;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';s jsonb;BEGIN
 SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id) FROM ravdic_shared_route_private.workspace_heads x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.mutation_id) FROM ravdic_shared_route_private.workspace_receipts x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.entity_kind,x.entity_id) FROM ravdic_shared_route_private.workspace_tombstones x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_projects x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_tasks x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.kind) FROM public.ai_mobile_workspace_records x)
 ) INTO s;
 IF s IS DISTINCT FROM current_setting('fixture.workspace_preserved_rows')::jsonb THEN RAISE EXCEPTION 'paused canonical data or legacy source changed';END IF;
 IF NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads WHERE user_id=a AND revision=4) OR NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id=a AND entity_kind='task' AND entity_id='dddddddd-dddd-4ddd-8ddd-dddddddddd01' AND deleted_revision=2)
 OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_map) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT FROM ravdic_shared_route_private.upload_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.delete_tickets) THEN RAISE EXCEPTION 'pause state drift';END IF;
END $pause$;

UPDATE ravdic_workspace_pilot_private.pilot_accounts SET authorized_at=now()-interval '2 hours',expires_at=now()-interval '1 hour' WHERE user_id='22222222-2222-4222-8222-222222222222';
SET ROLE authenticated;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';BEGIN
 BEGIN PERFORM public.ai_shared_workspace_read_v2(a);RAISE EXCEPTION 'paused read allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_apply_v2(a,4,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee05','{"action":"task_patch","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd03","patch":{"title":"paused write"}}');RAISE EXCEPTION 'paused write allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_receipt_v2(a,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee04');RAISE EXCEPTION 'paused receipt allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF public.ai_mobile_workspace_read_v1(a,'tasks')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' OR public.ai_mobile_workspace_write_v1(a,'tasks',0,gen_random_uuid(),'{"names":["stale"],"done":[]}')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' THEN RAISE EXCEPTION 'pause opened legacy mobile source';END IF;
 BEGIN UPDATE public.ai_projects SET name='pause legacy writer' WHERE user_id=a AND id='dddddddd-dddd-4ddd-8ddd-dddddddddd02';RAISE EXCEPTION 'pause opened legacy project writer';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN UPDATE public.ai_tasks SET title='pause legacy writer' WHERE user_id=a AND id='dddddddd-dddd-4ddd-8ddd-dddddddddd03';RAISE EXCEPTION 'pause opened legacy task writer';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 UPDATE public.ai_chats SET title='legacy chat still writable' WHERE user_id=a;
END $pause$;
RESET ROLE;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';s jsonb;BEGIN
 SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id) FROM ravdic_shared_route_private.workspace_heads x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.mutation_id) FROM ravdic_shared_route_private.workspace_receipts x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.entity_kind,x.entity_id) FROM ravdic_shared_route_private.workspace_tombstones x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_projects x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_tasks x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.kind) FROM public.ai_mobile_workspace_records x)
 ) INTO s;
 IF s IS DISTINCT FROM current_setting('fixture.workspace_preserved_rows')::jsonb THEN RAISE EXCEPTION 'paused canonical data or legacy source changed';END IF;
 IF NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads WHERE user_id=a AND revision=4) OR NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id=a AND entity_kind='task' AND entity_id='dddddddd-dddd-4ddd-8ddd-dddddddddd01' AND deleted_revision=2)
 OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_map) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT FROM ravdic_shared_route_private.upload_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.delete_tickets) THEN RAISE EXCEPTION 'pause state drift';END IF;
END $pause$;

UPDATE ravdic_workspace_pilot_private.pilot_accounts SET authorized_at=now(),expires_at=now()+interval '1 hour' WHERE user_id='22222222-2222-4222-8222-222222222222' AND NOT enrollment_allowed;
SET ROLE authenticated;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_read_v2(a);
 IF r IS DISTINCT FROM current_setting('fixture.workspace_preserved_read')::jsonb THEN RAISE EXCEPTION 'same IDs/revision/payload did not return';END IF;
 r:=public.ai_shared_workspace_receipt_v2(a,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee04');
 IF r IS DISTINCT FROM current_setting('fixture.workspace_preserved_receipt')::jsonb THEN RAISE EXCEPTION 'receipt changed during pause';END IF;
 IF public.ai_mobile_workspace_read_v1(a,'tasks')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' OR public.ai_mobile_workspace_write_v1(a,'tasks',0,gen_random_uuid(),'{"names":["stale"],"done":[]}')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' THEN RAISE EXCEPTION 'reopen lost old mobile fence';END IF;
 BEGIN PERFORM public.ai_shared_workspace_import_v2(a,4,gen_random_uuid(),gen_random_uuid(),'tasks','{"names":[],"done":[]}',repeat('0',64),true);RAISE EXCEPTION 'reopen allowed import';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $pause$;
RESET ROLE;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';s jsonb;BEGIN
 SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id) FROM ravdic_shared_route_private.workspace_heads x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.mutation_id) FROM ravdic_shared_route_private.workspace_receipts x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.entity_kind,x.entity_id) FROM ravdic_shared_route_private.workspace_tombstones x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_projects x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_tasks x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.kind) FROM public.ai_mobile_workspace_records x)
 ) INTO s;
 IF s IS DISTINCT FROM current_setting('fixture.workspace_preserved_rows')::jsonb THEN RAISE EXCEPTION 'paused canonical data or legacy source changed';END IF;
 IF NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads WHERE user_id=a AND revision=4) OR NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id=a AND entity_kind='task' AND entity_id='dddddddd-dddd-4ddd-8ddd-dddddddddd01' AND deleted_revision=2)
 OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_map) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT FROM ravdic_shared_route_private.upload_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.delete_tickets) THEN RAISE EXCEPTION 'pause state drift';END IF;
END $pause$;

UPDATE ravdic_workspace_pilot_private.control SET mode='disabled' WHERE singleton;
SET ROLE authenticated;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';BEGIN
 BEGIN PERFORM public.ai_shared_workspace_read_v2(a);RAISE EXCEPTION 'paused read allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_apply_v2(a,4,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee05','{"action":"task_patch","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd03","patch":{"title":"paused write"}}');RAISE EXCEPTION 'paused write allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_receipt_v2(a,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee04');RAISE EXCEPTION 'paused receipt allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF public.ai_mobile_workspace_read_v1(a,'tasks')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' OR public.ai_mobile_workspace_write_v1(a,'tasks',0,gen_random_uuid(),'{"names":["stale"],"done":[]}')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' THEN RAISE EXCEPTION 'pause opened legacy mobile source';END IF;
 BEGIN UPDATE public.ai_projects SET name='pause legacy writer' WHERE user_id=a AND id='dddddddd-dddd-4ddd-8ddd-dddddddddd02';RAISE EXCEPTION 'pause opened legacy project writer';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN UPDATE public.ai_tasks SET title='pause legacy writer' WHERE user_id=a AND id='dddddddd-dddd-4ddd-8ddd-dddddddddd03';RAISE EXCEPTION 'pause opened legacy task writer';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 UPDATE public.ai_chats SET title='legacy chat still writable' WHERE user_id=a;
END $pause$;
RESET ROLE;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';s jsonb;BEGIN
 SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id) FROM ravdic_shared_route_private.workspace_heads x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.mutation_id) FROM ravdic_shared_route_private.workspace_receipts x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.entity_kind,x.entity_id) FROM ravdic_shared_route_private.workspace_tombstones x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_projects x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_tasks x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.kind) FROM public.ai_mobile_workspace_records x)
 ) INTO s;
 IF s IS DISTINCT FROM current_setting('fixture.workspace_preserved_rows')::jsonb THEN RAISE EXCEPTION 'paused canonical data or legacy source changed';END IF;
 IF NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads WHERE user_id=a AND revision=4) OR NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id=a AND entity_kind='task' AND entity_id='dddddddd-dddd-4ddd-8ddd-dddddddddd01' AND deleted_revision=2)
 OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_map) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT FROM ravdic_shared_route_private.upload_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.delete_tickets) THEN RAISE EXCEPTION 'pause state drift';END IF;
END $pause$;

UPDATE ravdic_workspace_pilot_private.control SET mode='pilot' WHERE singleton;
-- Read as the first session; second session then edits with CAS.
SELECT set_config('fixture.session','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb81',false);
SET ROLE authenticated;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_read_v2(a);
 IF r IS DISTINCT FROM current_setting('fixture.workspace_preserved_read')::jsonb THEN RAISE EXCEPTION 'same IDs/revision/payload did not return';END IF;
 r:=public.ai_shared_workspace_receipt_v2(a,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee04');
 IF r IS DISTINCT FROM current_setting('fixture.workspace_preserved_receipt')::jsonb THEN RAISE EXCEPTION 'receipt changed during pause';END IF;
 IF public.ai_mobile_workspace_read_v1(a,'tasks')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' OR public.ai_mobile_workspace_write_v1(a,'tasks',0,gen_random_uuid(),'{"names":["stale"],"done":[]}')->>'status' IS DISTINCT FROM 'shared_workspace_v2_required' THEN RAISE EXCEPTION 'reopen lost old mobile fence';END IF;
 BEGIN PERFORM public.ai_shared_workspace_import_v2(a,4,gen_random_uuid(),gen_random_uuid(),'tasks','{"names":[],"done":[]}',repeat('0',64),true);RAISE EXCEPTION 'reopen allowed import';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $pause$;
RESET ROLE;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';s jsonb;BEGIN
 SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id) FROM ravdic_shared_route_private.workspace_heads x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.mutation_id) FROM ravdic_shared_route_private.workspace_receipts x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.entity_kind,x.entity_id) FROM ravdic_shared_route_private.workspace_tombstones x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_projects x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_tasks x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.kind) FROM public.ai_mobile_workspace_records x)
 ) INTO s;
 IF s IS DISTINCT FROM current_setting('fixture.workspace_preserved_rows')::jsonb THEN RAISE EXCEPTION 'paused canonical data or legacy source changed';END IF;
 IF NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads WHERE user_id=a AND revision=4) OR NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id=a AND entity_kind='task' AND entity_id='dddddddd-dddd-4ddd-8ddd-dddddddddd01' AND deleted_revision=2)
 OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_map) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT FROM ravdic_shared_route_private.upload_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.delete_tickets) THEN RAISE EXCEPTION 'pause state drift';END IF;
END $pause$;

SET ROLE authenticated;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_apply_v2(a,3,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee04','{"action":"task_create","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd03","patch":{"title":"retained task","projectId":"dddddddd-dddd-4ddd-8ddd-dddddddddd02","priority":2}}');
 IF r->>'state' IS DISTINCT FROM 'replayed' OR r->>'revision' IS DISTINCT FROM '4' OR r->>'appliedRevision' IS DISTINCT FROM '4' THEN RAISE EXCEPTION 'exact mutation replay after reopen failed';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,4,gen_random_uuid(),'{"action":"task_create","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd01","patch":{"title":"must not resurrect"}}');
 IF r->>'state' IS DISTINCT FROM 'gone' THEN RAISE EXCEPTION 'reopen lost tombstone';END IF;
END $pause$;
RESET ROLE;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';s jsonb;BEGIN
 SELECT jsonb_build_array(
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id) FROM ravdic_shared_route_private.workspace_heads x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.mutation_id) FROM ravdic_shared_route_private.workspace_receipts x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.entity_kind,x.entity_id) FROM ravdic_shared_route_private.workspace_tombstones x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_projects x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.ai_tasks x),
 (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.user_id,x.kind) FROM public.ai_mobile_workspace_records x)
 ) INTO s;
 IF s IS DISTINCT FROM current_setting('fixture.workspace_preserved_rows')::jsonb THEN RAISE EXCEPTION 'paused canonical data or legacy source changed';END IF;
 IF NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads WHERE user_id=a AND revision=4) OR NOT EXISTS(SELECT FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id=a AND entity_kind='task' AND entity_id='dddddddd-dddd-4ddd-8ddd-dddddddddd01' AND deleted_revision=2)
 OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_map) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT FROM ravdic_shared_route_private.upload_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.delete_tickets) THEN RAISE EXCEPTION 'pause state drift';END IF;
END $pause$;

SELECT set_config('fixture.session','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb82',false);
SET ROLE authenticated;
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_read_v2(a);
 IF r IS DISTINCT FROM current_setting('fixture.workspace_preserved_read')::jsonb THEN RAISE EXCEPTION 'second session reopen mismatch';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,3,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee05','{"action":"task_patch","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd03","patch":{"title":"after reopen"}}');
 IF r->>'state' IS DISTINCT FROM 'conflict' OR r->>'revision' IS DISTINCT FROM '4' THEN RAISE EXCEPTION 'stale edit after reopen accepted';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,4,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee05','{"action":"task_patch","id":"dddddddd-dddd-4ddd-8ddd-dddddddddd03","patch":{"title":"after reopen"}}');
 IF r->>'state' IS DISTINCT FROM 'saved' OR r->>'revision' IS DISTINCT FROM '5' THEN RAISE EXCEPTION 'second session edit after reopen failed %',r;END IF;
END $pause$;
SELECT set_config('fixture.session','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb81',false);
DO $pause$ DECLARE a constant uuid:='22222222-2222-4222-8222-222222222222';r jsonb;BEGIN
 r:=public.ai_shared_workspace_read_v2(a);
 IF r->>'revision' IS DISTINCT FROM '5' OR NOT EXISTS(SELECT FROM jsonb_array_elements(r->'payload'->'tasks') x WHERE x->>'id'='dddddddd-dddd-4ddd-8ddd-dddddddddd03' AND x->>'title'='after reopen' AND x->>'projectId'='dddddddd-dddd-4ddd-8ddd-dddddddddd02') THEN RAISE EXCEPTION 'first session refresh mismatch';END IF;
 BEGIN PERFORM public.ai_shared_chat_list_v2(a);RAISE EXCEPTION 'canonical chat opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_turn_prepare_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',gen_random_uuid(),gen_random_uuid(),1,'chatgpt','synthetic','medium');RAISE EXCEPTION 'turn opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_upload_prepare_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',gen_random_uuid(),1,'[]');RAISE EXCEPTION 'upload opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_delete_prepare_v2(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',gen_random_uuid(),1,true);RAISE EXCEPTION 'delete opened';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $pause$;
RESET ROLE;
DO $pause$ BEGIN
 IF (SELECT count(*) FROM ravdic_shared_route_private.workspace_heads)<>1 OR (SELECT count(*) FROM ravdic_shared_route_private.workspace_receipts)<>5 OR (SELECT count(*) FROM ravdic_shared_route_private.workspace_tombstones)<>1 OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_map) OR EXISTS(SELECT FROM ravdic_shared_route_private.heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.turns) OR EXISTS(SELECT FROM ravdic_shared_route_private.upload_batches) OR EXISTS(SELECT FROM ravdic_shared_route_private.delete_tickets) OR NOT EXISTS(SELECT FROM public.ai_chats WHERE title='legacy chat still writable') THEN RAISE EXCEPTION 'reopen route/receipt/legacy scope drift';END IF;
END $pause$;
SELECT 'WORKSPACE_POSTWRITE_PRODUCT_EXPIRY_GLOBAL_PAUSE_REOPEN_SAME_ROWS_RECEIPT_TOMBSTONE_CAS_FENCE_PASS';
-- Removing access or expiration closes only workspace, retaining seal; no hidden import/fallback.
UPDATE public.ravdic_user_products SET access_status='blocked' WHERE user_id='22222222-2222-4222-8222-222222222222';
SET ROLE authenticated;
DO $t$ BEGIN BEGIN PERFORM public.ai_shared_workspace_read_v2('22222222-2222-4222-8222-222222222222');RAISE EXCEPTION 'product revocation ignored';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $t$;
RESET ROLE;
UPDATE public.ravdic_user_products SET access_status='early_access' WHERE user_id='22222222-2222-4222-8222-222222222222';
UPDATE ravdic_workspace_pilot_private.pilot_accounts SET authorized_at=now()-interval '2 hours',expires_at=now()-interval '1 hour' WHERE user_id='22222222-2222-4222-8222-222222222222';
SET ROLE authenticated;
DO $t$ DECLARE a uuid:='22222222-2222-4222-8222-222222222222';BEGIN
 BEGIN PERFORM public.ai_shared_workspace_read_v2(a);RAISE EXCEPTION 'expired pilot continued';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF public.ai_mobile_workspace_read_v1(a,'tasks')->>'status'<>'shared_workspace_v2_required' THEN RAISE EXCEPTION 'seal removed by pilot expiry';END IF;
 UPDATE public.ai_chats SET title='legacy chat stays available' WHERE user_id=a;
END $t$;
RESET ROLE;
ROLLBACK;
DO $t$ BEGIN IF EXISTS(SELECT FROM ravdic_workspace_pilot_private.control WHERE mode<>'disabled') OR EXISTS(SELECT FROM ravdic_workspace_pilot_private.pilot_accounts) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR metadata_ready OR turn_ready OR delete_ready OR upload_ready OR workspace_ready) THEN RAISE EXCEPTION 'pilot fixture rollback';END IF;END $t$;
SELECT 'WORKSPACE_ONLY_GATE_AUTH_PRODUCT_AAL_CAS_FENCE_NO_IMPORT_CHAT_UNCHANGED_PASS';
