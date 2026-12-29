\set ON_ERROR_STOP on
DO $f$ BEGIN IF to_regnamespace('ravdic_shared_route_private') IS NOT NULL OR to_regnamespace('ravdic_chat_branch_private') IS NOT NULL THEN RAISE EXCEPTION 'review rollback not clean';END IF;END $f$;
\ir sync-phase-e-install-fixture.sql
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR chat_memory_ready OR chat_profile_ready OR chat_branch_ready OR chat_branch_dispatch_ready OR branch_client_writes_ready) OR EXISTS(SELECT 1 FROM ravdic_chat_branch_private.branches) OR EXISTS(SELECT 1 FROM ravdic_chat_memory_private.notes) THEN RAISE EXCEPTION 'default branch or memory not closed';END IF;
END $f$;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
UPDATE public.ai_chats SET title='old writer still works' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';m uuid:=gen_random_uuid();r jsonb;BEGIN
 INSERT INTO public.ai_messages(id,chat_id,role,content) VALUES(m,c,'user','legacy synthetic insert');
 UPDATE public.ai_messages SET content='legacy synthetic updated' WHERE id=m;
 IF (SELECT content FROM public.ai_messages WHERE id=m)<>'legacy synthetic updated' THEN RAISE EXCEPTION 'legacy update did not persist';END IF;
 DELETE FROM public.ai_messages WHERE id=m;
 IF EXISTS(SELECT 1 FROM public.ai_messages WHERE id=m) THEN RAISE EXCEPTION 'legacy delete did not persist';END IF;
 BEGIN INSERT INTO public.ai_messages(id,chat_id,role,content) VALUES(gen_random_uuid(),'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','user','foreign synthetic');RAISE EXCEPTION 'foreign insert accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN r:=public.ai_chat_branch_capability_v1(a,c);IF r->>'state'<>'disabled' THEN RAISE EXCEPTION 'disabled branch accepted';END IF;EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN r:=public.ai_chat_memory_read_v1(a,c);IF r->>'state'<>'disabled' THEN RAISE EXCEPTION 'disabled memory accepted';END IF;EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF (SELECT count(*) FROM public.ai_messages)<>2 OR EXISTS(SELECT 1 FROM ravdic_chat_branch_private.branches) OR EXISTS(SELECT 1 FROM ravdic_chat_branch_private.bindings) OR EXISTS(SELECT 1 FROM ravdic_chat_memory_private.notes) THEN RAISE EXCEPTION 'legacy data or closed branch changed';END IF;END $f$;
SELECT 'SYNC_PHASE_E_ROLLBACK_AND_DEFAULT_DISABLED_PASS';
