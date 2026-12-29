\set ON_ERROR_STOP on
-- Isolated SQL fixture only; real API byte verification is a separate required gate.
-- Exact ordinary/native candidate fixtures already contain their verified upload routines.
ALTER TABLE storage.objects ADD COLUMN IF NOT EXISTS archived_at timestamptz;
ALTER TABLE storage.objects ADD COLUMN IF NOT EXISTS is_delete_marker boolean DEFAULT false;
CREATE TABLE IF NOT EXISTS storage.buckets(id text PRIMARY KEY,public boolean NOT NULL,versioning_status text NOT NULL);
INSERT INTO storage.buckets VALUES('chat-attachments',false,'DISABLED') ON CONFLICT(id) DO NOTHING;
ALTER TABLE storage.buckets ADD COLUMN IF NOT EXISTS file_size_limit bigint DEFAULT 10485760;
UPDATE storage.buckets SET file_size_limit=10485760 WHERE id='chat-attachments';
\ir project-file-registry-fixture.sql
\ir project-file-copy-fixture.sql
\ir project-file-copy-intent-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_copy_capability_v1(uuid),public.ai_shared_project_file_manifest_v1(uuid,uuid,bigint,uuid[],boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_file_copy_reserve_v1(uuid,uuid,text,text,uuid,uuid,uuid,uuid,bigint,boolean),public.ai_shared_project_file_copy_inspect_v1(uuid,uuid,text,text,uuid,uuid),public.ai_shared_project_file_copy_claim_v1(uuid,uuid,text,text,uuid,uuid),public.ai_shared_project_file_copy_ack_v1(uuid,uuid,text,text,uuid,uuid,uuid,text,text) TO service_role;
UPDATE ravdic_shared_route_private.control SET project_files_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed01';r jsonb;BEGIN
 r:=public.ai_shared_project_file_copy_capability_v1(a);IF r->>'ordinary'<>'false' OR r->>'multi'<>'false' THEN RAISE EXCEPTION 'default copy enabled';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,2,gen_random_uuid(),jsonb_build_object('action','project_create','id',p,'patch',jsonb_build_object('name','Project copy fixture')));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'create %',r;END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET project_file_copy_ready=true;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed01';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed02';o uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed03';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';BEGIN
 INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES(o,'chat-attachments',a::text||'/project/'||p::text||'/'||f::text||'.txt','copy-source-v1','{"size":12,"mimetype":"text/plain"}');
 INSERT INTO ravdic_shared_route_private.project_files(id,user_id,project_id,request_id,digest,session_id,name,mime,bytes,ext,state,sha256,storage_id,storage_version) VALUES(f,a,p,gen_random_uuid(),decode(repeat('b',64),'hex'),s,'source.txt','text/plain',12,'txt','active',decode(repeat('a',64),'hex'),o,'copy-source-v1');
END $f$;
