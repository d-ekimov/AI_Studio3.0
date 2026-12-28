\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_gallery_real_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Fixture only';END IF;END $guard$;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE ROLE authenticator LOGIN NOINHERIT PASSWORD 'fixture-authenticator-only';
GRANT anon,authenticated,service_role TO authenticator;
REVOKE ALL ON SCHEMA auth FROM PUBLIC;
GRANT USAGE ON SCHEMA auth TO authenticated;
CREATE OR REPLACE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE SET search_path=''
AS $f$ SELECT coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb $f$;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE SET search_path=''
AS $f$ SELECT nullif(auth.jwt()->>'sub','')::uuid $f$;
GRANT EXECUTE ON FUNCTION auth.jwt(),auth.uid() TO authenticated;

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
CREATE TABLE public.media_generation_tasks(user_id uuid NOT NULL,id text NOT NULL,kind text NOT NULL,model_id text NOT NULL,mode text NOT NULL,status text NOT NULL,urls jsonb NOT NULL,reported_cost text,archived boolean NOT NULL DEFAULT false,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(user_id,id));
ALTER TABLE public.media_generation_tasks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.media_generation_tasks FROM PUBLIC,anon,authenticated,service_role;
