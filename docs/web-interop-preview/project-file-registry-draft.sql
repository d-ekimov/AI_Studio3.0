-- Isolated candidate: project file registry and upload reservation only.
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
 bytes bigint NOT NULL CHECK(bytes BETWEEN 1 AND 20971520),
 ext text NOT NULL CHECK(ext IN ('png','jpg','webp','gif','txt','pdf','docx','xlsx','csv','pptx')),
 object_key text GENERATED ALWAYS AS(user_id::text||'/project/'||project_id::text||'/'||id::text||'.'||ext) STORED,
 state text NOT NULL DEFAULT 'prepared' CHECK(state IN('prepared','claimed','verified','active','deleting')),
 claim_id uuid,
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

CREATE FUNCTION ravdic_shared_route_private.project_file_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 SELECT project_files_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RAISE EXCEPTION 'project files unavailable' USING ERRCODE='42501';END IF;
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
 OR p_bytes IS NULL OR p_bytes NOT BETWEEN 1 AND 20971520 THEN RETURN jsonb_build_object('state','invalid');END IF;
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
ROLLBACK;
