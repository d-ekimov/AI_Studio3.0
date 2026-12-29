-- Isolated candidate: project file registry, reservation, service claim/verification and CAS commit.
-- NOT AN INSTALLABLE MIGRATION. No upload/download/delete worker yet. Default disabled; rollback.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN project_files_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_shared_route_private.project_files(
 id uuid PRIMARY KEY,
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 project_id uuid NOT NULL REFERENCES public.ai_projects(id) ON DELETE RESTRICT,
 request_id uuid NOT NULL,
 digest bytea NOT NULL CHECK(octet_length(digest)=32),
 session_id uuid NOT NULL,
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 255),
 mime text NOT NULL,
 bytes bigint NOT NULL CHECK(bytes BETWEEN 1 AND 10485760),
 ext text NOT NULL CHECK(ext IN ('png','jpg','webp','gif','txt','pdf','docx','xlsx','csv','pptx')),
 object_key text GENERATED ALWAYS AS(user_id::text||'/project/'||project_id::text||'/'||id::text||'.'||ext) STORED,
 state text NOT NULL DEFAULT 'prepared' CHECK(state IN('prepared','claimed','verified','active','deleting')),
 claim_id uuid,
 cleanup_claim_id uuid,
 sha256 bytea CHECK(sha256 IS NULL OR octet_length(sha256)=32),
 storage_id uuid,
 storage_version text,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(user_id,request_id),UNIQUE(object_key),
 CHECK(state NOT IN('verified','active') OR (sha256 IS NOT NULL AND storage_id IS NOT NULL AND storage_version IS NOT NULL)),
 CHECK(state<>'claimed' OR claim_id IS NOT NULL)
);
CREATE INDEX project_files_owner_project ON ravdic_shared_route_private.project_files(user_id,project_id,state,id);
CREATE TABLE ravdic_shared_route_private.project_file_tombstones(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 id uuid NOT NULL,
 request_id uuid NOT NULL,
 digest bytea NOT NULL CHECK(octet_length(digest)=32),
 PRIMARY KEY(user_id,id), UNIQUE(user_id,request_id)
);
ALTER TABLE ravdic_shared_route_private.project_files ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.project_file_tombstones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.project_files,ravdic_shared_route_private.project_file_tombstones FROM PUBLIC,anon,authenticated,service_role;

-- A previous permissive chat attachment policy must never grant project-file direct access.
-- All reads/writes to this namespace will go through a session-fenced service worker.
CREATE POLICY project_files_private_namespace ON storage.objects AS RESTRICTIVE FOR ALL TO anon,authenticated
 USING (bucket_id<>'chat-attachments' OR split_part(name,'/',2)<>'project')
 WITH CHECK (bucket_id<>'chat-attachments' OR split_part(name,'/',2)<>'project');

CREATE FUNCTION ravdic_shared_route_private.project_file_bucket_ready() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM storage.buckets b WHERE b.id='chat-attachments' AND b.public IS FALSE AND b.file_size_limit>=10485760
 AND ((to_jsonb(b)?'versioning_status' AND to_jsonb(b)->>'versioning_status'='DISABLED') OR (NOT(to_jsonb(b)?'versioning_status') AND to_regclass('storage.object_versions') IS NULL)))
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.project_file_bucket_ready() FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ravdic_shared_route_private.project_file_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 SELECT project_files_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.project_file_bucket_ready() THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
 RETURN u;
END $f$;

CREATE FUNCTION ravdic_shared_route_private.project_file_extension(p_name text,p_mime text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT CASE
  WHEN lower(p_name) LIKE '%.png' AND p_mime='image/png' THEN 'png'
  WHEN (lower(p_name) LIKE '%.jpg' OR lower(p_name) LIKE '%.jpeg') AND p_mime='image/jpeg' THEN 'jpg'
  WHEN lower(p_name) LIKE '%.webp' AND p_mime='image/webp' THEN 'webp'
  WHEN lower(p_name) LIKE '%.gif' AND p_mime='image/gif' THEN 'gif'
  WHEN lower(p_name) LIKE '%.txt' AND p_mime='text/plain' THEN 'txt'
  WHEN lower(p_name) LIKE '%.pdf' AND p_mime='application/pdf' THEN 'pdf'
  WHEN lower(p_name) LIKE '%.docx' AND p_mime='application/vnd.openxmlformats-officedocument.wordprocessingml.document' THEN 'docx'
  WHEN lower(p_name) LIKE '%.xlsx' AND p_mime='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' THEN 'xlsx'
  WHEN lower(p_name) LIKE '%.csv' AND p_mime='text/csv' THEN 'csv'
  WHEN lower(p_name) LIKE '%.pptx' AND p_mime='application/vnd.openxmlformats-officedocument.presentationml.presentation' THEN 'pptx'
  ELSE NULL END
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.project_file_owner(uuid),ravdic_shared_route_private.project_file_extension(text,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.ai_shared_project_file_prepare_v1(p_expected uuid,p_project uuid,p_file uuid,p_request uuid,p_revision bigint,p_name text,p_mime text,p_bytes bigint,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;sid uuid;rev bigint;d bytea;e text;rec ravdic_shared_route_private.project_files%ROWTYPE;
BEGIN
 u:=ravdic_shared_route_private.project_file_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_project IS NULL OR p_file IS NULL OR p_request IS NULL OR p_revision IS NULL OR p_revision<0
 OR p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 1 AND 255 OR p_name ~ '[[:cntrl:]/]' OR position(chr(92) IN p_name)>0
 OR p_bytes IS NULL OR p_bytes NOT BETWEEN 1 AND 10485760 THEN RETURN jsonb_build_object('state','invalid');END IF;
 e:=ravdic_shared_route_private.project_file_extension(p_name,p_mime);IF e IS NULL THEN RETURN jsonb_build_object('state','unsupported');END IF;
 sid:=(auth.jwt()->>'session_id')::uuid;IF sid IS NULL THEN RAISE EXCEPTION 'session required' USING ERRCODE='42501';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 SELECT revision INTO STRICT rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE user_id=u AND id=p_project) THEN RETURN jsonb_build_object('state','not_found');END IF;
 d:=sha256(convert_to(jsonb_build_object('kind','project_file_prepare_v1','project',p_project,'file',p_file,'revision',p_revision,'name',p_name,'mime',p_mime,'bytes',p_bytes)::text,'UTF8'));
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_file_tombstones WHERE user_id=u AND (id=p_file OR request_id=p_request)) THEN RETURN jsonb_build_object('state','gone');END IF;
 SELECT * INTO rec FROM ravdic_shared_route_private.project_files WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN
  IF rec.digest IS DISTINCT FROM d OR rec.session_id IS DISTINCT FROM sid THEN RETURN jsonb_build_object('state','request_conflict');END IF;
  RETURN jsonb_build_object('state',rec.state,'fileId',rec.id,'revision',rev);
 END IF;
 IF rev<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',rev);END IF;
 IF (SELECT count(*) FROM ravdic_shared_route_private.project_files WHERE user_id=u AND project_id=p_project)>=100
 OR (SELECT coalesce(sum(bytes),0) FROM ravdic_shared_route_private.project_files WHERE user_id=u)+p_bytes>209715200
 THEN RETURN jsonb_build_object('state','capacity');END IF;
 BEGIN
 INSERT INTO ravdic_shared_route_private.project_files(id,user_id,project_id,request_id,digest,session_id,name,mime,bytes,ext)
 VALUES(p_file,u,p_project,p_request,d,sid,p_name,p_mime,p_bytes,e);
 EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('state','conflict','revision',rev);END;
 RETURN jsonb_build_object('state','prepared','fileId',p_file,'revision',rev);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_file_prepare_v1(uuid,uuid,uuid,uuid,bigint,text,text,bigint,boolean) FROM PUBLIC,anon,authenticated,service_role;
-- Do not grant execution until upload verification, cleanup, and deletion recovery are implemented and tested.
-- Service-only upload lifecycle, bound to verified session and exact Storage metadata.
CREATE FUNCTION public.ai_shared_project_file_claim_v1(p_owner uuid,p_session uuid,p_aal text,p_project uuid,p_file uuid,p_claim uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.project_files%ROWTYPE;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT project_files_ready AND workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.project_file_bucket_ready() OR NOT ravdic_shared_route_private.workspace_sealed(p_owner) THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
 IF p_file IS NULL OR p_claim IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=p_owner AND project_id=p_project AND id=p_file AND session_id=p_session FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF f.state<>'prepared' THEN RETURN jsonb_build_object('state',f.state);END IF;
 IF EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=f.object_key) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 UPDATE ravdic_shared_route_private.project_files SET state='claimed',claim_id=p_claim,updated_at=clock_timestamp() WHERE id=f.id;
 RETURN jsonb_build_object('state','claimed','fileId',f.id,'claimId',p_claim,'objectKey',f.object_key,'name',f.name,'mime',f.mime,'bytes',f.bytes);
END $f$;

CREATE FUNCTION public.ai_shared_project_file_verify_v1(p_owner uuid,p_session uuid,p_aal text,p_file uuid,p_claim uuid,p_storage_id uuid,p_storage_version text,p_sha256 text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.project_files%ROWTYPE;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT project_files_ready AND workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.project_file_bucket_ready() OR NOT ravdic_shared_route_private.workspace_sealed(p_owner) THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
 IF p_file IS NULL OR p_claim IS NULL OR p_storage_id IS NULL OR p_storage_version IS NULL OR length(p_storage_version) NOT BETWEEN 1 AND 128 OR p_sha256 IS NULL OR p_sha256 !~ '^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=p_owner AND id=p_file AND session_id=p_session FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF f.claim_id IS DISTINCT FROM p_claim THEN RETURN jsonb_build_object('state','claim_conflict');END IF;
 IF f.state IN('verified','active') THEN
  IF f.storage_id=p_storage_id AND f.storage_version=p_storage_version AND f.sha256=decode(p_sha256,'hex') THEN RETURN jsonb_build_object('state',f.state,'fileId',f.id);END IF;
  RETURN jsonb_build_object('state','claim_conflict');
 END IF;
 IF f.state<>'claimed' THEN RETURN jsonb_build_object('state',f.state);END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.id=p_storage_id AND o.bucket_id='chat-attachments' AND o.name=f.object_key AND o.version=p_storage_version AND o.metadata->>'size'=f.bytes::text AND o.metadata->>'mimetype'=f.mime) THEN RETURN jsonb_build_object('state','verification_pending');END IF;
 UPDATE ravdic_shared_route_private.project_files SET state='verified',storage_id=p_storage_id,storage_version=p_storage_version,sha256=decode(p_sha256,'hex'),updated_at=clock_timestamp() WHERE id=f.id;
 RETURN jsonb_build_object('state','verified','fileId',f.id);
END $f$;

CREATE TABLE ravdic_shared_route_private.project_file_receipt_scope(
 user_id uuid NOT NULL, mutation_id uuid NOT NULL,file_id uuid NOT NULL,
 PRIMARY KEY(user_id,mutation_id),
 FOREIGN KEY(user_id,mutation_id) REFERENCES ravdic_shared_route_private.workspace_receipts(user_id,mutation_id) ON DELETE CASCADE
);
ALTER TABLE ravdic_shared_route_private.project_file_receipt_scope ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.project_file_receipt_scope FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.ai_shared_project_file_commit_v1(p_expected uuid,p_project uuid,p_file uuid,p_revision bigint,p_mutation uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;sid uuid;rev bigint;d bytea;f ravdic_shared_route_private.project_files%ROWTYPE;r ravdic_shared_route_private.workspace_receipts%ROWTYPE;BEGIN
 u:=ravdic_shared_route_private.project_file_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_project IS NULL OR p_file IS NULL OR p_revision IS NULL OR p_revision<0 OR p_mutation IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 sid:=(auth.jwt()->>'session_id')::uuid;IF sid IS NULL THEN RAISE EXCEPTION 'session required' USING ERRCODE='42501';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 SELECT revision INTO STRICT rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u FOR UPDATE;
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=u AND id=p_file AND project_id=p_project AND session_id=sid FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 d:=sha256(convert_to(jsonb_build_object('kind','project_file_commit_v1','file',p_file,'project',p_project,'revision',p_revision,'sha256',encode(f.sha256,'hex'))::text,'UTF8'));
 SELECT * INTO r FROM ravdic_shared_route_private.workspace_receipts WHERE user_id=u AND mutation_id=p_mutation;
 IF FOUND THEN
  IF r.digest IS DISTINCT FROM d OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_file_receipt_scope WHERE user_id=u AND mutation_id=p_mutation AND file_id=p_file) THEN RETURN jsonb_build_object('state','request_conflict','revision',rev);END IF;
  RETURN jsonb_build_object('state','replayed','fileId',p_file,'currentState',f.state,'appliedRevision',r.applied_revision,'revision',rev);
 END IF;
 IF f.state<>'verified' THEN RETURN jsonb_build_object('state',f.state,'revision',rev);END IF;
 IF rev<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',rev);END IF;
 IF rev>=9007199254740991 THEN RETURN jsonb_build_object('state','capacity');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE id=p_project AND user_id=u) OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.id=f.storage_id AND o.bucket_id='chat-attachments' AND o.name=f.object_key AND o.version=f.storage_version AND o.metadata->>'size'=f.bytes::text AND o.metadata->>'mimetype'=f.mime) THEN RETURN jsonb_build_object('state','verification_pending');END IF;
 UPDATE ravdic_shared_route_private.project_files SET state='active',updated_at=clock_timestamp() WHERE id=f.id;
 UPDATE ravdic_shared_route_private.workspace_heads SET revision=rev+1 WHERE user_id=u;
 INSERT INTO ravdic_shared_route_private.workspace_receipts VALUES(u,p_mutation,d,rev+1);
 INSERT INTO ravdic_shared_route_private.project_file_receipt_scope VALUES(u,p_mutation,p_file);
 RETURN jsonb_build_object('state','saved','fileId',p_file,'mutationId',p_mutation,'appliedRevision',rev+1,'revision',rev+1);
END $f$;
CREATE FUNCTION public.ai_shared_project_files_read_v1(p_expected uuid,p_project uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;rev bigint;data jsonb;pending jsonb;sid uuid;BEGIN
 u:=ravdic_shared_route_private.project_file_owner(p_expected);
 sid:=(auth.jwt()->>'session_id')::uuid;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 IF NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE user_id=u AND id=p_project) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT revision INTO STRICT rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'mime',mime,'bytes',bytes,'createdAt',created_at) ORDER BY created_at,id),'[]'::jsonb) INTO data FROM ravdic_shared_route_private.project_files WHERE user_id=u AND project_id=p_project AND state='active';
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'mime',mime,'bytes',bytes,'state',state,'canCommit',state='verified' AND session_id=sid) ORDER BY created_at,id),'[]'::jsonb) INTO pending FROM ravdic_shared_route_private.project_files WHERE user_id=u AND project_id=p_project AND state<>'active';
 RETURN jsonb_build_object('state','ready','projectId',p_project,'revision',rev,'files',data,'pending',pending);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_file_claim_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_shared_project_file_verify_v1(uuid,uuid,text,uuid,uuid,uuid,text,text),public.ai_shared_project_file_commit_v1(uuid,uuid,uuid,bigint,uuid,boolean),public.ai_shared_project_files_read_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
-- Intentionally no GRANT before worker, deletion, recovery and test completion.

-- Explicit delete intent. A still-claimed upload must reconcile; never erase an uncertain object.
CREATE FUNCTION public.ai_shared_project_file_delete_prepare_v1(p_expected uuid,p_project uuid,p_file uuid,p_revision bigint,p_mutation uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;rev bigint;d bytea;f ravdic_shared_route_private.project_files%ROWTYPE;r ravdic_shared_route_private.workspace_receipts%ROWTYPE;BEGIN
 u:=ravdic_shared_route_private.project_file_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_project IS NULL OR p_file IS NULL OR p_revision IS NULL OR p_revision<0 OR p_mutation IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 SELECT revision INTO STRICT rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u FOR UPDATE;
 d:=sha256(convert_to(jsonb_build_object('kind','project_file_delete_v1','file',p_file,'project',p_project,'revision',p_revision)::text,'UTF8'));
 SELECT * INTO r FROM ravdic_shared_route_private.workspace_receipts WHERE user_id=u AND mutation_id=p_mutation;
 IF FOUND THEN
  IF r.digest IS DISTINCT FROM d OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_file_receipt_scope WHERE user_id=u AND mutation_id=p_mutation AND file_id=p_file) THEN RETURN jsonb_build_object('state','request_conflict','revision',rev);END IF;
  RETURN jsonb_build_object('state','replayed','fileId',p_file,'appliedRevision',r.applied_revision,'revision',rev,'deleted',EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_file_tombstones WHERE user_id=u AND id=p_file));
 END IF;
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=u AND id=p_file AND project_id=p_project FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF f.state='claimed' THEN RETURN jsonb_build_object('state','cleanup_pending','revision',rev);END IF;
 IF f.state='deleting' THEN RETURN jsonb_build_object('state','deleting','revision',rev);END IF;
 IF rev<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',rev);END IF;
 IF rev>=9007199254740991 THEN RETURN jsonb_build_object('state','capacity');END IF;
 UPDATE ravdic_shared_route_private.project_files SET state='deleting',updated_at=clock_timestamp() WHERE id=f.id;
 UPDATE ravdic_shared_route_private.workspace_heads SET revision=rev+1 WHERE user_id=u;
 INSERT INTO ravdic_shared_route_private.workspace_receipts VALUES(u,p_mutation,d,rev+1);
 INSERT INTO ravdic_shared_route_private.project_file_receipt_scope VALUES(u,p_mutation,p_file);
 RETURN jsonb_build_object('state','deleting','fileId',p_file,'mutationId',p_mutation,'appliedRevision',rev+1,'revision',rev+1);
END $f$;

CREATE FUNCTION public.ai_shared_project_file_cleanup_claim_v1(p_owner uuid,p_session uuid,p_aal text,p_project uuid,p_file uuid,p_claim uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.project_files%ROWTYPE;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT project_files_ready AND workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.project_file_bucket_ready() OR NOT ravdic_shared_route_private.workspace_sealed(p_owner) THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
 IF p_file IS NULL OR p_claim IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=p_owner AND project_id=p_project AND id=p_file FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF f.state<>'deleting' THEN RETURN jsonb_build_object('state',f.state);END IF;
 -- Unknown object at an unverified path cannot be deleted blindly. Reconcile first.
 IF EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=f.object_key AND (o.id IS DISTINCT FROM f.storage_id OR o.version IS DISTINCT FROM f.storage_version)) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 IF f.cleanup_claim_id IS NOT NULL THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 UPDATE ravdic_shared_route_private.project_files SET cleanup_claim_id=p_claim,updated_at=clock_timestamp() WHERE id=f.id;
 RETURN jsonb_build_object('state','claimed','fileId',f.id,'claimId',p_claim,'objectKey',f.object_key,'storageId',f.storage_id,'storageVersion',f.storage_version);
END $f$;

CREATE FUNCTION public.ai_shared_project_file_cleanup_finish_v1(p_owner uuid,p_session uuid,p_aal text,p_file uuid,p_claim uuid,p_api_absent boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.project_files%ROWTYPE;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT project_files_ready AND workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.project_file_bucket_ready() OR NOT ravdic_shared_route_private.workspace_sealed(p_owner) THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
 IF p_file IS NULL OR p_claim IS NULL OR p_api_absent IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=p_owner AND id=p_file FOR UPDATE;
 IF NOT FOUND THEN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_file_tombstones WHERE user_id=p_owner AND id=p_file) THEN RETURN jsonb_build_object('state','deleted','fileId',p_file);END IF;RETURN jsonb_build_object('state','not_found');END IF;
 IF f.state<>'deleting' OR f.cleanup_claim_id IS DISTINCT FROM p_claim THEN RETURN jsonb_build_object('state','claim_conflict');END IF;
 IF EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND (o.name=f.object_key OR o.id=f.storage_id)) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 INSERT INTO ravdic_shared_route_private.project_file_tombstones VALUES(p_owner,f.id,f.request_id,f.digest);
 DELETE FROM ravdic_shared_route_private.project_files WHERE id=f.id;
 RETURN jsonb_build_object('state','deleted','fileId',p_file);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_file_delete_prepare_v1(uuid,uuid,uuid,bigint,uuid,boolean),public.ai_shared_project_file_cleanup_claim_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_shared_project_file_cleanup_finish_v1(uuid,uuid,text,uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
-- Future worker must verify claim and exact frozen Storage identity before calling Storage API;
-- no raw SQL deletion of storage.objects. An ambiguous cleanup remains pending.

-- Private read binding: worker checks again after download/hash, before releasing bytes to caller.
CREATE FUNCTION public.ai_shared_project_file_read_binding_v1(p_owner uuid,p_session uuid,p_aal text,p_project uuid,p_file uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.project_files%ROWTYPE;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT project_files_ready AND workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.project_file_bucket_ready() OR NOT ravdic_shared_route_private.workspace_sealed(p_owner) THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=p_owner AND project_id=p_project AND id=p_file AND state='active';
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.id=f.storage_id AND o.bucket_id='chat-attachments' AND o.name=f.object_key AND o.version=f.storage_version AND o.metadata->>'size'=f.bytes::text AND o.metadata->>'mimetype'=f.mime) THEN RETURN jsonb_build_object('state','verification_pending');END IF;
 RETURN jsonb_build_object('state','active','fileId',f.id,'objectKey',f.object_key,'name',f.name,'mime',f.mime,'bytes',f.bytes,'sha256',encode(f.sha256,'hex'),'storageId',f.storage_id,'storageVersion',f.storage_version);
END $f$;

-- Resolve only a definitively terminated upload claim. The worker must not have a pending
-- upload request/URL that could write later. Unknown outcomes remain claimed.
CREATE FUNCTION public.ai_shared_project_file_fail_claim_v1(p_owner uuid,p_session uuid,p_aal text,p_file uuid,p_claim uuid,p_terminal boolean,p_api_absent boolean,p_storage_id uuid,p_storage_version text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.project_files%ROWTYPE;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT project_files_ready AND workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.project_file_bucket_ready() OR NOT ravdic_shared_route_private.workspace_sealed(p_owner) THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
 IF p_terminal IS DISTINCT FROM true OR p_file IS NULL OR p_claim IS NULL THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=p_owner AND id=p_file AND session_id=p_session FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF f.claim_id IS DISTINCT FROM p_claim THEN RETURN jsonb_build_object('state','claim_conflict');END IF;
 IF f.state<>'claimed' THEN RETURN jsonb_build_object('state',f.state);END IF;
 IF p_api_absent IS TRUE THEN
  IF p_storage_id IS NOT NULL OR p_storage_version IS NOT NULL OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=f.object_key) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 ELSE
  IF p_storage_id IS NULL OR p_storage_version IS NULL OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE id=p_storage_id AND bucket_id='chat-attachments' AND name=f.object_key AND version=p_storage_version) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 END IF;
 UPDATE ravdic_shared_route_private.project_files SET state='deleting',storage_id=p_storage_id,storage_version=p_storage_version,updated_at=clock_timestamp() WHERE id=f.id;
 RETURN jsonb_build_object('state','deleting','fileId',f.id);
END $f$;

-- After a cleanup receipt is lost, the worker may check exact claim and path only.
-- It may finalize verified absence; it must not automatically issue another delete.
CREATE FUNCTION public.ai_shared_project_file_cleanup_status_v1(p_owner uuid,p_session uuid,p_aal text,p_project uuid,p_file uuid,p_claim uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.project_files%ROWTYPE;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT project_files_ready AND workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.project_file_bucket_ready() OR NOT ravdic_shared_route_private.workspace_sealed(p_owner) THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=p_owner AND project_id=p_project AND id=p_file AND state='deleting' AND cleanup_claim_id=p_claim;
 IF NOT FOUND THEN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_file_tombstones WHERE user_id=p_owner AND id=p_file) THEN RETURN jsonb_build_object('state','deleted','fileId',p_file);END IF;RETURN jsonb_build_object('state','not_found');END IF;
 IF EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=f.object_key AND (o.id IS DISTINCT FROM f.storage_id OR o.version IS DISTINCT FROM f.storage_version)) THEN RETURN jsonb_build_object('state','cleanup_pending');END IF;
 RETURN jsonb_build_object('state','cleanup_pending','fileId',f.id,'claimId',p_claim,'objectKey',f.object_key,'storageId',f.storage_id,'storageVersion',f.storage_version,'objectPresent',EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=f.object_key));
END $f$;
CREATE FUNCTION public.ai_shared_project_files_capability_v1(p_expected uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN u:=ravdic_shared_route_private.workspace_owner(p_expected);SELECT project_files_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;RETURN jsonb_build_object('version',1,'enabled',ready AND ravdic_shared_route_private.project_file_bucket_ready(),'maxFileBytes',10485760);END $f$;

-- Explicit project deletion error, independent of feature flag. Replace exact anchor in current function;
-- abort if the anchor changed, never overwrite a production function with a stale copy.
DO $guard$
DECLARE body text;anchor text:='IF operation=''project_delete'' AND EXISTS(SELECT 1 FROM public.ai_tasks WHERE project_id=entity AND user_id<>u) THEN RETURN jsonb_build_object(''state'',''reference_conflict'');END IF;';patch text;
BEGIN
 SELECT pg_get_functiondef('public.ai_shared_workspace_apply_v2(uuid,bigint,uuid,jsonb)'::regprocedure) INTO STRICT body;
 IF (length(body)-length(replace(body,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'workspace project delete anchor changed';END IF;
 patch:=anchor||E'\n IF operation=''project_delete'' AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_files WHERE project_id=entity) THEN RETURN jsonb_build_object(''state'',''project_files_pending'',''revision'',head.revision);END IF;';
 EXECUTE replace(body,anchor,patch);
END $guard$;
REVOKE ALL ON FUNCTION public.ai_shared_project_file_read_binding_v1(uuid,uuid,text,uuid,uuid),public.ai_shared_project_file_fail_claim_v1(uuid,uuid,text,uuid,uuid,boolean,boolean,uuid,text),public.ai_shared_project_file_cleanup_status_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_shared_project_files_capability_v1(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.ai_shared_project_file_observe_upload_v1(p_owner uuid,p_session uuid,p_aal text,p_file uuid,p_claim uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE f ravdic_shared_route_private.project_files%ROWTYPE;o storage.objects%ROWTYPE;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT project_files_ready AND workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.project_file_bucket_ready() OR NOT ravdic_shared_route_private.workspace_sealed(p_owner) THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 SELECT * INTO f FROM ravdic_shared_route_private.project_files WHERE user_id=p_owner AND id=p_file AND session_id=p_session AND claim_id=p_claim AND state='claimed';
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO o FROM storage.objects WHERE bucket_id='chat-attachments' AND name=f.object_key;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF o.version IS NULL THEN RETURN jsonb_build_object('state','verification_pending');END IF;
 RETURN jsonb_build_object('state','observed','fileId',f.id,'objectKey',f.object_key,'storageId',o.id,'storageVersion',o.version,'bytes',o.metadata->>'size','mime',o.metadata->>'mimetype');
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_file_observe_upload_v1(uuid,uuid,text,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

ROLLBACK;
