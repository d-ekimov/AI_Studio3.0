\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_gallery_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Fixture only';END IF;END $guard$;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY,deleted_at timestamptz,is_anonymous boolean NOT NULL DEFAULT false,banned_until timestamptz,email_confirmed_at timestamptz,phone_confirmed_at timestamptz);
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),not_after timestamptz,oauth_client_id uuid,aal text NOT NULL);
CREATE TABLE auth.mfa_factors(user_id uuid NOT NULL REFERENCES auth.users(id),status text NOT NULL);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $f$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $f$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $f$ SELECT coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb $f$;
CREATE SCHEMA ravdic_mobile_session_gate_private;
REVOKE ALL ON SCHEMA ravdic_mobile_session_gate_private FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_mobile_session_gate_private.current_account(p_expected uuid) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE a uuid:=auth.uid(); claims jsonb:=auth.jwt(); sid_text text; sess auth.sessions%ROWTYPE;
BEGIN
 sid_text:=claims->>'session_id';
 IF a IS NULL OR a IS DISTINCT FROM p_expected OR claims->>'role' IS DISTINCT FROM 'authenticated' OR claims->>'client_id' IS NOT NULL OR sid_text IS NULL OR sid_text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN false; END IF;
 SELECT * INTO sess FROM auth.sessions WHERE id=sid_text::uuid AND user_id=a AND (not_after IS NULL OR not_after>statement_timestamp()) AND oauth_client_id IS NULL;
 IF NOT FOUND THEN RETURN false; END IF;
 RETURN EXISTS(SELECT 1 FROM auth.users u WHERE u.id=a AND u.is_anonymous IS false AND u.deleted_at IS NULL AND (u.banned_until IS NULL OR u.banned_until<=statement_timestamp()) AND (u.email_confirmed_at IS NOT NULL OR u.phone_confirmed_at IS NOT NULL))
 AND (NOT EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=a AND f.status::text='verified') OR ((claims->>'aal')='aal2' AND sess.aal::text='aal2')) IS TRUE;
END $f$;
REVOKE ALL ON FUNCTION ravdic_mobile_session_gate_private.current_account(uuid) FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO auth.users(id,email_confirmed_at) VALUES('10000000-0000-4000-8000-000000000001',now()),('10000000-0000-4000-8000-000000000002',now());
INSERT INTO auth.sessions VALUES('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',NULL,NULL,'aal1'),('30000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002',NULL,NULL,'aal1');
CREATE SCHEMA storage;
CREATE TABLE storage.buckets(id text PRIMARY KEY,name text NOT NULL,public boolean NOT NULL DEFAULT false,file_size_limit bigint,allowed_mime_types text[]);
CREATE TABLE storage.objects(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),bucket_id text NOT NULL REFERENCES storage.buckets(id),name text NOT NULL);
ALTER TABLE storage.buckets ENABLE ROW LEVEL SECURITY;
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
-- Deliberately permissive preexisting policy; restrictive gallery boundary must still win.
CREATE POLICY fixture_existing_bucket_access ON storage.buckets FOR ALL TO anon,authenticated USING(true) WITH CHECK(true);
CREATE POLICY fixture_existing_object_access ON storage.objects FOR ALL TO anon,authenticated USING(true) WITH CHECK(true);
GRANT USAGE ON SCHEMA storage TO anon,authenticated,service_role;
GRANT SELECT,INSERT,UPDATE,DELETE ON storage.buckets,storage.objects TO anon,authenticated,service_role;
ALTER ROLE service_role BYPASSRLS;
INSERT INTO storage.buckets VALUES('fixture-other','fixture-other',false,1024,NULL);
INSERT INTO storage.objects(bucket_id,name) VALUES('fixture-other','unchanged');
