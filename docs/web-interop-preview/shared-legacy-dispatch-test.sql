\set ON_ERROR_STOP on
\ir shared-route-fence-test.sql
\ir shared-legacy-dispatch-candidate.sql
UPDATE ravdic_shared_route_private.control SET mode='disabled';
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN PERFORM public.ai_shared_legacy_dispatch_begin_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11');RAISE EXCEPTION 'client begin allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE r jsonb;BEGIN
 r:=public.ai_shared_legacy_dispatch_begin_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11');IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'begin failed';END IF;
 r:=public.ai_shared_legacy_dispatch_begin_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11');IF r->>'state'<>'duplicate' THEN RAISE EXCEPTION 'duplicate admitted';END IF;
 r:=public.ai_shared_legacy_dispatch_finish_v2('22222222-2222-4222-8222-222222222222','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11','response_ready');IF r->>'state'<>'denied' THEN RAISE EXCEPTION 'foreign finish accepted';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET mode='draining';
SET ROLE authenticated;
UPDATE public.ai_chats SET title='old reply can persist' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE r jsonb;BEGIN
 r:=public.ai_shared_legacy_dispatch_begin_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa12');IF r->>'state'<>'sealed' THEN RAISE EXCEPTION 'new old generation allowed while draining';END IF;
 r:=public.ai_shared_legacy_dispatch_begin_v2('22222222-2222-4222-8222-222222222222','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb11');IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'other owner blocked';END IF;
 r:=public.ai_shared_legacy_dispatch_finish_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11','response_ready');IF r->>'state'<>'recorded' THEN RAISE EXCEPTION 'old receipt lost';END IF;
 r:=public.ai_shared_legacy_dispatch_finish_v2('22222222-2222-4222-8222-222222222222','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb11','unknown');IF r->>'state'<>'recorded' THEN RAISE EXCEPTION 'unknown receipt lost';END IF;
 r:=public.ai_shared_legacy_dispatch_finish_v2('22222222-2222-4222-8222-222222222222','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb11','response_ready');IF r->>'state'<>'conflict' THEN RAISE EXCEPTION 'unknown rewritten';END IF;
 r:=public.ai_shared_legacy_dispatch_drain_status_v2('11111111-1111-4111-8111-111111111111');IF r->>'response_ready'<>'1' OR r->>'activation_ready'<>'false' THEN RAISE EXCEPTION 'unconfirmed old persistence not retained';END IF;
 RAISE NOTICE 'SHARED_LEGACY_DISPATCH_DRAIN_PASS old request admitted once, new request denied while draining, old writes retained, cross-owner denied, unknown not overwritten, activation false';
END $f$;
RESET ROLE;
