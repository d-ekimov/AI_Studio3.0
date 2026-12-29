-- SQL-state fixture only; actual Storage byte/API tests are a separate required gate.
\set ON_ERROR_STOP on
\ir canonical-workspace-v2-test.sql
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $f$ SELECT jsonb_build_object('session_id',coalesce(nullif(current_setting('fixture.session',true),''),'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81')) $f$;
CREATE SCHEMA storage;
CREATE TABLE storage.buckets(id text PRIMARY KEY,public boolean NOT NULL,file_size_limit bigint,versioning_status text NOT NULL);
INSERT INTO storage.buckets VALUES('chat-attachments',false,10485760,'DISABLED');
CREATE TABLE storage.objects(id uuid PRIMARY KEY,bucket_id text NOT NULL,name text NOT NULL,version text,metadata jsonb,UNIQUE(bucket_id,name));
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA storage TO anon,authenticated,service_role;
GRANT SELECT,INSERT,UPDATE,DELETE ON storage.objects TO anon,authenticated,service_role;
CREATE POLICY fixture_old_permissive ON storage.objects FOR ALL TO anon,authenticated USING(true) WITH CHECK(true);
\ir project-file-registry-fixture.sql
-- Explicit grants for synthetic fixture only; production draft intentionally has none.
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_prepare_v1(uuid,uuid,uuid,uuid,bigint,text,text,bigint,boolean),public.ai_shared_project_file_commit_v1(uuid,uuid,uuid,bigint,uuid,boolean),public.ai_shared_project_files_read_v1(uuid,uuid),public.ai_shared_project_file_delete_prepare_v1(uuid,uuid,uuid,bigint,uuid,boolean),public.ai_shared_project_files_capability_v1(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_claim_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_shared_project_file_verify_v1(uuid,uuid,text,uuid,uuid,uuid,text,text),public.ai_shared_project_file_cleanup_claim_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_shared_project_file_cleanup_finish_v1(uuid,uuid,text,uuid,uuid,boolean),public.ai_shared_project_file_read_binding_v1(uuid,uuid,text,uuid,uuid),public.ai_shared_project_file_fail_claim_v1(uuid,uuid,text,uuid,uuid,boolean,boolean,uuid,text),public.ai_shared_project_file_cleanup_status_v1(uuid,uuid,text,uuid,uuid,uuid) TO service_role;
UPDATE ravdic_shared_route_private.control SET workspace_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';r jsonb;BEGIN
 r:=public.ai_shared_project_files_capability_v1(a);IF r->>'enabled'<>'false' OR r->>'maxFileBytes'<>'10485760' THEN RAISE EXCEPTION 'bad default';END IF;
 BEGIN PERFORM public.ai_shared_project_files_read_v1(a,p);RAISE EXCEPTION 'disabled route';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN INSERT INTO storage.objects VALUES(gen_random_uuid(),'chat-attachments',a::text||'/project/'||p::text||'/synthetic.png','v1','{}');RAISE EXCEPTION 'direct project upload bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 INSERT INTO storage.objects VALUES(gen_random_uuid(),'chat-attachments',a::text||'/old-chat/synthetic.png','v0','{}');
 r:=public.ai_shared_workspace_apply_v2(a,7,gen_random_uuid(),jsonb_build_object('action','project_create','id',p,'patch',jsonb_build_object('name','Project files fixture')));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'create %',r;END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET project_files_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03';r jsonb;BEGIN
 r:=public.ai_shared_project_file_prepare_v1(a,p,f,rq,8,'fixture.png','image/png',8,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent %',r;END IF;
 r:=public.ai_shared_project_file_prepare_v1(a,p,f,rq,8,'fixture.png','image/png',10485761,true);IF r->>'state'<>'invalid' THEN RAISE EXCEPTION 'oversize %',r;END IF;
 r:=public.ai_shared_project_file_prepare_v1(a,p,f,rq,8,'fixture.exe','image/png',8,true);IF r->>'state'<>'unsupported' THEN RAISE EXCEPTION 'extension %',r;END IF;
 r:=public.ai_shared_project_file_prepare_v1(a,p,f,rq,8,'fixture.png','image/png',8,true);IF r->>'state'<>'prepared' OR r->>'revision'<>'8' OR r?'objectKey' THEN RAISE EXCEPTION 'prepare %',r;END IF;
 r:=public.ai_shared_project_file_prepare_v1(a,p,f,rq,8,'fixture.png','image/png',8,true);IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'replay %',r;END IF;
 r:=public.ai_shared_project_file_prepare_v1(a,p,f,rq,8,'other.png','image/png',8,true);IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'digest %',r;END IF;
 r:=public.ai_shared_workspace_apply_v2(a,8,gen_random_uuid(),jsonb_build_object('action','project_delete','id',p,'confirmed',true));IF r->>'state'<>'project_files_pending' THEN RAISE EXCEPTION 'pending project deletion %',r;END IF;
 BEGIN PERFORM public.ai_shared_project_file_claim_v1(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',p,f,gen_random_uuid());RAISE EXCEPTION 'client service claim';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_project_files_read_v1('22222222-2222-4222-8222-222222222222',p);RAISE EXCEPTION 'wrong owner';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';sid uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad04';o uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad05';r jsonb;BEGIN
 BEGIN PERFORM public.ai_shared_project_file_claim_v1(a,gen_random_uuid(),'aal2',p,f,c);RAISE EXCEPTION 'invalid session';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_shared_project_file_claim_v1(a,sid,'aal2',p,f,c);IF r->>'state'<>'claimed' OR r->>'objectKey'<>a::text||'/project/'||p::text||'/'||f::text||'.png' THEN RAISE EXCEPTION 'claim %',r;END IF;
 r:=public.ai_shared_project_file_claim_v1(a,sid,'aal2',p,f,c);IF r?'objectKey' THEN RAISE EXCEPTION 'duplicate upload claim';END IF;
 r:=public.ai_shared_project_file_verify_v1(a,sid,'aal2',f,c,o,'v1',repeat('a',64));IF r->>'state'<>'verification_pending' THEN RAISE EXCEPTION 'metadata missing %',r;END IF;
 -- Synthetic metadata only, not a real Storage write.
 INSERT INTO storage.objects VALUES(o,'chat-attachments',a::text||'/project/'||p::text||'/'||f::text||'.png','v1','{"size":7,"mimetype":"image/png"}');
 r:=public.ai_shared_project_file_verify_v1(a,sid,'aal2',f,c,o,'v1',repeat('a',64));IF r->>'state'<>'verification_pending' THEN RAISE EXCEPTION 'wrong size %',r;END IF;
 UPDATE storage.objects SET metadata='{"size":8,"mimetype":"image/png"}' WHERE id=o;
 r:=public.ai_shared_project_file_verify_v1(a,sid,'aal2',f,c,o,'v1',repeat('a',64));IF r->>'state'<>'verified' THEN RAISE EXCEPTION 'verify %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad06';r jsonb;BEGIN
 r:=public.ai_shared_workspace_apply_v2(a,8,gen_random_uuid(),jsonb_build_object('action','project_patch','id',p,'patch',jsonb_build_object('notes','edited while uploading')));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'edit %',r;END IF;
 r:=public.ai_shared_project_file_commit_v1(a,p,f,8,m,true);IF r->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale commit %',r;END IF;
 r:=public.ai_shared_project_file_commit_v1(a,p,f,9,m,true);IF r->>'state'<>'saved' OR r->>'revision'<>'10' THEN RAISE EXCEPTION 'commit %',r;END IF;
 r:=public.ai_shared_project_file_commit_v1(a,p,f,9,m,true);IF r->>'state'<>'replayed' THEN RAISE EXCEPTION 'commit replay %',r;END IF;
 r:=public.ai_shared_project_files_read_v1(a,p);IF jsonb_array_length(r->'files')<>1 OR r->'files'->0->>'id'<>f::text OR r::text LIKE '%objectKey%' THEN RAISE EXCEPTION 'list %',r;END IF;
 IF EXISTS(SELECT 1 FROM storage.objects WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad05') THEN RAISE EXCEPTION 'direct download leaked';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';sid uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';r jsonb;BEGIN
 r:=public.ai_shared_project_file_read_binding_v1(a,sid,'aal2',p,f);IF r->>'state'<>'active' OR r->>'sha256'<>repeat('a',64) THEN RAISE EXCEPTION 'binding %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad07';r jsonb;BEGIN
 r:=public.ai_shared_project_file_delete_prepare_v1(a,p,f,10,m,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'delete consent %',r;END IF;
 r:=public.ai_shared_project_file_delete_prepare_v1(a,p,f,10,m,true);IF r->>'state'<>'deleting' OR r->>'revision'<>'11' THEN RAISE EXCEPTION 'delete %',r;END IF;
 r:=public.ai_shared_project_files_read_v1(a,p);IF jsonb_array_length(r->'files')<>0 THEN RAISE EXCEPTION 'deleting item visible';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,11,gen_random_uuid(),jsonb_build_object('action','project_delete','id',p,'confirmed',true));IF r->>'state'<>'project_files_pending' THEN RAISE EXCEPTION 'delete before physical cleanup %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';sid uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad08';r jsonb;BEGIN
 r:=public.ai_shared_project_file_read_binding_v1(a,sid,'aal2',p,f);IF r->>'state'<>'not_found' THEN RAISE EXCEPTION 'deleting read %',r;END IF;
 r:=public.ai_shared_project_file_cleanup_claim_v1(a,sid,'aal2',p,f,c);IF r->>'state'<>'claimed' THEN RAISE EXCEPTION 'cleanup claim %',r;END IF;
 r:=public.ai_shared_project_file_cleanup_claim_v1(a,sid,'aal2',p,f,c);IF r->>'state'<>'cleanup_pending' OR r?'objectKey' THEN RAISE EXCEPTION 'duplicate delete claim';END IF;
 r:=public.ai_shared_project_file_cleanup_status_v1(a,sid,'aal2',p,f,c);IF r->>'state'<>'cleanup_pending' OR NOT r?'objectKey' THEN RAISE EXCEPTION 'cleanup status %',r;END IF;
 r:=public.ai_shared_project_file_cleanup_finish_v1(a,sid,'aal2',f,c,true);IF r->>'state'<>'cleanup_pending' THEN RAISE EXCEPTION 'metadata exists %',r;END IF;
 -- Fixture-only metadata removal simulates a successful Storage API operation, not production behavior.
 DELETE FROM storage.objects WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad05';
 r:=public.ai_shared_project_file_cleanup_finish_v1(a,sid,'aal2',f,c,false);IF r->>'state'<>'cleanup_pending' THEN RAISE EXCEPTION 'API absence not proved %',r;END IF;
 r:=public.ai_shared_project_file_cleanup_finish_v1(a,sid,'aal2',f,c,true);IF r->>'state'<>'deleted' THEN RAISE EXCEPTION 'cleanup finish %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad07';r jsonb;BEGIN
 r:=public.ai_shared_project_file_delete_prepare_v1(a,p,f,10,m,true);IF r->>'state'<>'replayed' OR r->>'deleted'<>'true' THEN RAISE EXCEPTION 'delete receipt %',r;END IF;
 r:=public.ai_shared_project_file_prepare_v1(a,p,f,gen_random_uuid(),11,'fixture.png','image/png',8,true);IF r->>'state'<>'gone' THEN RAISE EXCEPTION 'resurrection %',r;END IF;
 r:=public.ai_shared_workspace_apply_v2(a,11,gen_random_uuid(),jsonb_build_object('action','project_delete','id',p,'confirmed',true));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'project final deletion %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_files) OR (SELECT count(*) FROM ravdic_shared_route_private.project_file_tombstones)<>1 OR (SELECT count(*) FROM storage.objects)<>1 THEN RAISE EXCEPTION 'unexpected data remained';END IF;
 RAISE NOTICE 'PROJECT_FILE_SQL_LIFECYCLE_PASS registry, private RLS, exact CAS, metadata verification, cleanup gate and tombstone';
END $f$;