-- Additive, closed identity enrollment; no content write path. Requires fresh verified backup and separate approval.
-- This exact installer creates only a disabled module. Never run as an unreviewed migration.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='15s';
LOCK TABLE public.ai_mobile_workspace_records IN ACCESS SHARE MODE;
DO $guard$ DECLARE actual text; BEGIN
 SELECT result.fingerprint INTO actual FROM (
WITH rels AS (
 SELECT c.oid,n.nspname,c.relname,c.relrowsecurity,c.relforcerowsecurity
 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
 WHERE (n.nspname='public' AND c.relname='ai_mobile_workspace_records') OR (n.nspname='auth' AND c.relname IN('users','sessions','mfa_factors'))
), cols AS (
 SELECT r.nspname,r.relname,a.attnum,a.attname,pg_catalog.format_type(a.atttypid,a.atttypmod) AS data_type,a.attnotnull
 FROM rels r JOIN pg_catalog.pg_attribute a ON a.attrelid=r.oid WHERE a.attnum>0 AND NOT a.attisdropped
), policies AS (
 SELECT r.nspname,r.relname,p.polname,p.polpermissive,p.polcmd,array(SELECT CASE WHEN q=0 THEN 'public' ELSE pg_catalog.pg_get_userbyid(q)::text END FROM unnest(p.polroles) q ORDER BY 1) AS roles,pg_catalog.pg_get_expr(p.polqual,p.polrelid) AS using_expr,pg_catalog.pg_get_expr(p.polwithcheck,p.polrelid) AS check_expr FROM rels r JOIN pg_catalog.pg_policy p ON p.polrelid=r.oid
), grants AS (
 SELECT nspname,relname,relrowsecurity,relforcerowsecurity,has_table_privilege('authenticated',oid,'SELECT,INSERT,UPDATE,DELETE') AS auth_direct,has_table_privilege('anon',oid,'SELECT,INSERT,UPDATE,DELETE') AS anon_direct FROM rels
), constraints AS (
 SELECT r.nspname,r.relname,c.conname,c.contype,pg_catalog.pg_get_constraintdef(c.oid) AS def FROM rels r JOIN pg_catalog.pg_constraint c ON c.conrelid=r.oid
), fn AS (
 SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args,pg_get_functiondef(p.oid) def,has_function_privilege('authenticated',p.oid,'EXECUTE') auth_execute,has_function_privilege('anon',p.oid,'EXECUTE') anon_execute FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
 WHERE (n.nspname='auth' AND p.proname IN('uid','jwt')) OR (n.nspname='public' AND p.proname IN('ai_mobile_chat_cloud_authorized_v1','ai_mobile_workspace_read_v1','ai_mobile_workspace_write_v1','ai_mobile_workspace_payload_valid_v1')) OR (n.nspname='ravdic_mobile_session_gate_private' AND p.proname IN('applies','current_account'))
), snapshot AS (
 SELECT jsonb_build_object('columns',(SELECT jsonb_agg(to_jsonb(cols) ORDER BY nspname,relname,attnum) FROM cols),'policies',(SELECT jsonb_agg(to_jsonb(policies) ORDER BY nspname,relname,polname) FROM policies),'grants',(SELECT jsonb_agg(to_jsonb(grants) ORDER BY nspname,relname) FROM grants),'constraints',(SELECT jsonb_agg(to_jsonb(constraints) ORDER BY nspname,relname,conname) FROM constraints),'functions',(SELECT jsonb_agg(to_jsonb(fn) ORDER BY nspname,proname,args) FROM fn)) AS data
)
SELECT encode(sha256(convert_to(data::text,'UTF8')),'hex') AS fingerprint,(SELECT count(*) FROM rels) AS relations,(SELECT count(*) FROM cols) AS columns,(SELECT count(*) FROM fn) AS functions FROM snapshot
 ) result;
 IF actual IS DISTINCT FROM '11fe966708166803ed71c33745e6bab325d1eb67ee2a3230a1c9ed35337bec77' OR to_regnamespace('ravdic_workspace_identity_private') IS NOT NULL
 OR to_regprocedure('public.ai_mobile_workspace_identity_read_v2(uuid,text)') IS NOT NULL
 OR to_regprocedure('public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid)') IS NOT NULL
 OR has_table_privilege('authenticated','public.ai_mobile_workspace_records','SELECT,INSERT,UPDATE,DELETE')
 OR position('hashtextextended(p_expected_user::text||'':mobile-workspace:''||p_kind,0)' IN pg_get_functiondef('public.ai_mobile_workspace_write_v1(uuid,text,bigint,uuid,jsonb)'::regprocedure))=0
 THEN RAISE EXCEPTION 'Workspace identity dependency drift; stop before schema changes'; END IF;
END $guard$;

CREATE SCHEMA ravdic_workspace_identity_private;
REVOKE ALL ON SCHEMA ravdic_workspace_identity_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ravdic_workspace_identity_private.control(singleton boolean PRIMARY KEY CHECK(singleton),mode text NOT NULL CHECK(mode IN('disabled','pilot')));
INSERT INTO ravdic_workspace_identity_private.control VALUES(true,'disabled');
CREATE TABLE ravdic_workspace_identity_private.pilot_accounts(user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,enabled boolean NOT NULL DEFAULT false,allowed_until timestamptz NOT NULL);
CREATE TABLE ravdic_workspace_identity_private.heads(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,kind text NOT NULL CHECK(kind IN('tasks','projects')),revision bigint NOT NULL CHECK(revision>0),mutation_id uuid NOT NULL,
 payload_sha256 bytea NOT NULL CHECK(octet_length(payload_sha256)=32),active_tasks integer NOT NULL CHECK(active_tasks BETWEEN 0 AND 10000),PRIMARY KEY(user_id,kind)
);
CREATE TABLE ravdic_workspace_identity_private.identities(
 user_id uuid NOT NULL,kind text NOT NULL,project_local_id text NOT NULL,slot integer NOT NULL CHECK(slot BETWEEN 0 AND 9999),stable_id uuid NOT NULL DEFAULT gen_random_uuid(),
 PRIMARY KEY(user_id,kind,stable_id),UNIQUE(user_id,kind,project_local_id,slot),
 FOREIGN KEY(user_id,kind) REFERENCES ravdic_workspace_identity_private.heads(user_id,kind) ON DELETE CASCADE,
 CHECK((kind='tasks' AND project_local_id='') OR (kind='projects' AND length(project_local_id) BETWEEN 1 AND 128))
);
ALTER TABLE ravdic_workspace_identity_private.control ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_workspace_identity_private.pilot_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_workspace_identity_private.heads ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_workspace_identity_private.identities ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_workspace_identity_private FROM PUBLIC,anon,authenticated,service_role;

-- Explicit authenticated account, current Supabase session, verified contact and MFA with product gate.
CREATE FUNCTION ravdic_workspace_identity_private.assert_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE a uuid:=auth.uid(); jwt jsonb:=auth.jwt(); sid text; sess auth.sessions%ROWTYPE;
BEGIN
 IF a IS NULL OR a IS DISTINCT FROM p_expected OR NOT EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.control WHERE singleton AND mode='pilot')
 OR NOT EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.pilot_accounts WHERE user_id=a AND enabled AND allowed_until>clock_timestamp()) THEN
 RAISE EXCEPTION 'Closed workspace identity preview unavailable' USING ERRCODE='42501'; END IF;
 sid:=jwt->>'session_id';
 IF jwt->>'role' IS DISTINCT FROM 'authenticated' OR jwt->>'client_id' IS NOT NULL OR sid IS NULL OR sid !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO sess FROM auth.sessions WHERE id=sid::uuid AND user_id=a AND oauth_client_id IS NULL AND (not_after IS NULL OR not_after>clock_timestamp());
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=a AND u.deleted_at IS NULL AND NOT u.is_anonymous AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) AND (u.email_confirmed_at IS NOT NULL OR u.phone_confirmed_at IS NOT NULL))
 OR (EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=a AND f.status::text='verified') AND ((jwt->>'aal') IS DISTINCT FROM 'aal2' OR sess.aal::text IS DISTINCT FROM 'aal2'))
 OR NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(a),false) THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 RETURN a;
END $f$;

-- Same advisory lock as v1 writer; never assigns a replacement UUID after a legacy write.
-- A digest verifies exact source payload but is never returned; task names/details remain solely in the v1 source.
CREATE FUNCTION ravdic_workspace_identity_private.get_or_enroll(p_expected uuid,p_kind text,p_enroll boolean,p_revision bigint,p_mutation uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a uuid; item public.ai_mobile_workspace_records%ROWTYPE; h ravdic_workspace_identity_private.heads%ROWTYPE; has_head boolean; has_source boolean; sig bytea; n integer; rows jsonb;
BEGIN
 a:=ravdic_workspace_identity_private.assert_owner(p_expected);
 IF p_kind IS NULL OR p_kind NOT IN('tasks','projects') OR p_enroll IS NULL OR (p_enroll AND (p_revision IS NULL OR p_revision<1 OR p_mutation IS NULL)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(a::text||':mobile-workspace:'||p_kind,0));
 a:=ravdic_workspace_identity_private.assert_owner(p_expected);
 SELECT * INTO h FROM ravdic_workspace_identity_private.heads WHERE user_id=a AND kind=p_kind;
 has_head:=FOUND;
 SELECT * INTO item FROM public.ai_mobile_workspace_records WHERE user_id=a AND kind=p_kind;
 has_source:=FOUND;
 IF NOT has_source THEN RETURN jsonb_build_object('status',CASE WHEN has_head THEN 'legacy_conflict' ELSE 'missing' END,'kind',p_kind,'revision',0); END IF;
 IF NOT public.ai_mobile_workspace_payload_valid_v1(p_kind,item.payload) THEN RETURN jsonb_build_object('status','unsupported','kind',p_kind,'revision',item.revision); END IF;
 sig:=sha256(convert_to(item.payload::text,'UTF8'));
 IF has_head AND (h.revision IS DISTINCT FROM item.revision OR h.mutation_id IS DISTINCT FROM item.mutation_id OR h.payload_sha256 IS DISTINCT FROM sig) THEN
 RETURN jsonb_build_object('status','legacy_conflict','kind',p_kind,'revision',item.revision); END IF;
 IF p_enroll AND (p_revision IS DISTINCT FROM item.revision OR p_mutation IS DISTINCT FROM item.mutation_id) THEN RETURN jsonb_build_object('status','conflict','kind',p_kind,'revision',item.revision); END IF;
 IF NOT has_head AND NOT p_enroll THEN RETURN jsonb_build_object('status','not_enrolled','kind',p_kind,'revision',item.revision,'mutation_id',item.mutation_id); END IF;
 IF p_kind='tasks' THEN n:=jsonb_array_length(item.payload->'names');
 ELSE SELECT coalesce(sum(jsonb_array_length(p->'tasks')),0)::integer INTO n FROM jsonb_array_elements(item.payload) p; END IF;
 IF n>10000 THEN RETURN jsonb_build_object('status','unsupported','kind',p_kind,'revision',item.revision); END IF;
 IF NOT has_head THEN
  -- Last permission check before the first insert. Enrollment never updates the v1 workspace.
  a:=ravdic_workspace_identity_private.assert_owner(p_expected);
  INSERT INTO ravdic_workspace_identity_private.heads(user_id,kind,revision,mutation_id,payload_sha256,active_tasks) VALUES(a,p_kind,item.revision,item.mutation_id,sig,n);
  IF p_kind='tasks' THEN
   INSERT INTO ravdic_workspace_identity_private.identities(user_id,kind,project_local_id,slot)
   SELECT a,p_kind,'',(ord-1)::integer FROM jsonb_array_elements(item.payload->'names') WITH ORDINALITY AS e(v,ord);
  ELSE
   INSERT INTO ravdic_workspace_identity_private.identities(user_id,kind,project_local_id,slot)
   SELECT a,p_kind,p->>'id',(tord-1)::integer FROM jsonb_array_elements(item.payload) p CROSS JOIN LATERAL jsonb_array_elements(p->'tasks') WITH ORDINALITY AS t(v,tord);
  END IF;
 ELSE
  IF h.active_tasks<>n THEN RAISE EXCEPTION 'Identity metadata invariant' USING ERRCODE='55000'; END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('project_id',NULLIF(i.project_local_id,''),'slot',i.slot,'task_id',i.stable_id) ORDER BY i.project_local_id COLLATE "C",i.slot),'[]'::jsonb) INTO rows FROM ravdic_workspace_identity_private.identities i WHERE i.user_id=a AND i.kind=p_kind;
 IF jsonb_array_length(rows)<>n THEN RAISE EXCEPTION 'Identity metadata invariant' USING ERRCODE='55000'; END IF;
 a:=ravdic_workspace_identity_private.assert_owner(p_expected);
 RETURN jsonb_build_object('status','ready','kind',p_kind,'revision',item.revision,'mutation_id',item.mutation_id,'identities',rows);
END $f$;

-- Only these exact private entry points may be executed by the authenticated caller.
CREATE FUNCTION ravdic_workspace_identity_private.read_current(p_expected uuid,p_kind text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $f$
 SELECT ravdic_workspace_identity_private.get_or_enroll(p_expected,p_kind,false,NULL,NULL);
$f$;
CREATE FUNCTION ravdic_workspace_identity_private.enroll_current(p_expected uuid,p_kind text,p_revision bigint,p_mutation uuid) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $f$
 SELECT ravdic_workspace_identity_private.get_or_enroll(p_expected,p_kind,true,p_revision,p_mutation);
$f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_workspace_identity_private FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA ravdic_workspace_identity_private TO authenticated;
GRANT EXECUTE ON FUNCTION ravdic_workspace_identity_private.read_current(uuid,text),ravdic_workspace_identity_private.enroll_current(uuid,text,bigint,uuid) TO authenticated;

CREATE FUNCTION public.ai_mobile_workspace_identity_read_v2(p_expected_user uuid,p_kind text) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path='' AS $f$
 SELECT ravdic_workspace_identity_private.read_current(p_expected_user,p_kind);
$f$;
CREATE FUNCTION public.ai_mobile_workspace_identity_enroll_v2(p_expected_user uuid,p_kind text,p_revision bigint,p_mutation uuid) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path='' AS $f$
 SELECT ravdic_workspace_identity_private.enroll_current(p_expected_user,p_kind,p_revision,p_mutation);
$f$;
REVOKE ALL ON FUNCTION public.ai_mobile_workspace_identity_read_v2(uuid,text),public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_mobile_workspace_identity_read_v2(uuid,text),public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid) TO authenticated;

DO $post$ DECLARE t text; r text; f record; BEGIN
 IF (SELECT count(*) FROM ravdic_workspace_identity_private.control WHERE singleton AND mode='disabled')<>1
 OR EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.pilot_accounts UNION ALL SELECT 1 FROM ravdic_workspace_identity_private.heads UNION ALL SELECT 1 FROM ravdic_workspace_identity_private.identities)
 OR (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='ravdic_workspace_identity_private' AND c.relkind='r' AND c.relrowsecurity)<>4
 THEN RAISE EXCEPTION 'Closed identity installation invariant'; END IF;
 FOR r IN SELECT unnest(ARRAY['anon','authenticated','service_role']) LOOP
  FOR t IN SELECT unnest(ARRAY['control','pilot_accounts','heads','identities']) LOOP
   IF has_table_privilege(r,'ravdic_workspace_identity_private.'||t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'Unexpected direct grant'; END IF;
  END LOOP;
  FOR f IN SELECT p.oid,p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='ravdic_workspace_identity_private' LOOP
   IF has_function_privilege(r,f.oid,'EXECUTE') IS DISTINCT FROM (r='authenticated' AND f.proname IN('read_current','enroll_current')) THEN RAISE EXCEPTION 'Unexpected private function grant'; END IF;
  END LOOP;
  IF has_function_privilege(r,'public.ai_mobile_workspace_identity_read_v2(uuid,text)','EXECUTE') IS DISTINCT FROM (r='authenticated')
  OR has_function_privilege(r,'public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid)','EXECUTE') IS DISTINCT FROM (r='authenticated') THEN RAISE EXCEPTION 'Unexpected wrapper grant'; END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid IN('public.ai_mobile_workspace_identity_read_v2(uuid,text)'::regprocedure,'public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid)'::regprocedure) AND p.prosecdef) THEN RAISE EXCEPTION 'Wrapper must be invoker'; END IF;
END $post$;
COMMIT;
