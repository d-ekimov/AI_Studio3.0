\set ON_ERROR_STOP on
DO $f$ BEGIN IF to_regnamespace('ravdic_shared_route_private') IS NOT NULL THEN RAISE EXCEPTION 'review rollback not clean';END IF;END $f$;
\ir sync-phase-f-install-fixture.sql
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR project_memory_ready OR canonical_project_selection_ready OR project_files_ready) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_files) THEN RAISE EXCEPTION 'default project files not closed';END IF;END $f$;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01';object_id uuid:=gen_random_uuid();r jsonb;BEGIN
 INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES(object_id,'chat-attachments',a::text||'/chat/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/synthetic.txt','v1','{}');
 DELETE FROM storage.objects WHERE storage.objects.id=object_id;
 BEGIN INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES(gen_random_uuid(),'chat-attachments',a::text||'/project/'||p::text||'/synthetic.txt','v1','{}');RAISE EXCEPTION 'direct project path permitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN r:=public.ai_shared_project_file_prepare_v1(a,p,gen_random_uuid(),gen_random_uuid(),0,'fixture.txt','text/plain',1,true);IF r->>'state'<>'disabled' THEN RAISE EXCEPTION 'disabled project file route accepted';END IF;EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN r:=public.ai_shared_project_memory_read_v1(a,p);IF r->>'state'<>'disabled' THEN RAISE EXCEPTION 'disabled project memory accepted';END IF;EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_files) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_memory) OR EXISTS(SELECT 1 FROM storage.objects WHERE name LIKE '%/project/%') THEN RAISE EXCEPTION 'closed project data changed';END IF;END $f$;
SELECT 'SYNC_PHASE_F_ROLLBACK_AND_DEFAULT_DISABLED_PASS';
