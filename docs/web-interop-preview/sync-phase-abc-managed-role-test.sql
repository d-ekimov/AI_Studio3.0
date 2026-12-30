\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_phase_c_fixture' THEN RAISE EXCEPTION 'FIXTURE ONLY';END IF;END $guard$;
BEGIN;
-- Simulate managed auth ownership, not a production grant request.
CREATE ROLE fixture_managed_auth NOLOGIN;
CREATE ROLE fixture_installer NOLOGIN CREATEROLE NOINHERIT NOBYPASSRLS;
ALTER SCHEMA auth OWNER TO fixture_managed_auth;
ALTER FUNCTION auth.uid() OWNER TO fixture_managed_auth;
REVOKE ALL ON SCHEMA auth FROM PUBLIC;
GRANT USAGE ON SCHEMA auth TO fixture_installer;
GRANT EXECUTE ON FUNCTION auth.uid() TO PUBLIC;
GRANT CREATE ON DATABASE ravdic_phase_c_fixture TO fixture_installer;
SET ROLE fixture_installer;
CREATE ROLE fixture_writer NOLOGIN NOINHERIT NOBYPASSRLS;
DO $t$ BEGIN IF has_schema_privilege(current_user,'auth','USAGE WITH GRANT OPTION') OR has_function_privilege(current_user,'auth.uid()','EXECUTE WITH GRANT OPTION') OR NOT has_schema_privilege(current_user,'auth','USAGE') OR NOT has_function_privilege(current_user,'auth.uid()','EXECUTE') THEN RAISE EXCEPTION 'managed privilege fixture mismatch';END IF;END $t$;
-- Exact unsupported GRANT motif from Phase A; PostgreSQL may warn instead of error.
GRANT USAGE ON SCHEMA auth TO fixture_writer;
GRANT EXECUTE ON FUNCTION auth.uid() TO fixture_writer;
DO $t$ BEGIN IF has_schema_privilege('fixture_writer','auth','USAGE') THEN RAISE EXCEPTION 'unsupported grant silently elevated';END IF;END $t$;
CREATE SCHEMA fixture_private;
REVOKE ALL ON SCHEMA fixture_private FROM PUBLIC;
GRANT USAGE ON SCHEMA fixture_private TO fixture_writer;
-- Supported narrow wrapper, only identity from request JWT context.
-- It is not a general-purpose definer SQL transport and receives no arbitrary subject.
CREATE FUNCTION fixture_private.request_uid() RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$ SELECT auth.uid() $f$;
REVOKE ALL ON FUNCTION fixture_private.request_uid() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION fixture_private.request_uid() TO fixture_writer;
CREATE TABLE fixture_private.rows(user_id uuid PRIMARY KEY);
INSERT INTO fixture_private.rows VALUES('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
ALTER TABLE fixture_private.rows ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON fixture_private.rows TO fixture_writer;
CREATE POLICY only_self ON fixture_private.rows FOR SELECT TO fixture_writer USING(user_id=fixture_private.request_uid());
RESET ROLE;
SET ROLE fixture_writer;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false);
DO $t$ BEGIN
 BEGIN PERFORM auth.uid();RAISE EXCEPTION 'direct Auth schema access unexpectedly allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF fixture_private.request_uid() IS DISTINCT FROM '11111111-1111-4111-8111-111111111111'::uuid OR (SELECT count(*) FROM fixture_private.rows)<>1 OR EXISTS(SELECT 1 FROM fixture_private.rows WHERE user_id='22222222-2222-4222-8222-222222222222') THEN RAISE EXCEPTION 'wrapper identity isolation';END IF;
END $t$;
SELECT set_config('fixture.requester','',false);
DO $t$ BEGIN IF fixture_private.request_uid() IS NOT NULL OR EXISTS(SELECT 1 FROM fixture_private.rows) THEN RAISE EXCEPTION 'unauthenticated wrapper leaked';END IF;END $t$;
RESET ROLE;
ROLLBACK;
DO $t$ BEGIN IF to_regnamespace('fixture_private') IS NOT NULL OR to_regrole('fixture_writer') IS NOT NULL OR to_regrole('fixture_installer') IS NOT NULL OR to_regrole('fixture_managed_auth') IS NOT NULL THEN RAISE EXCEPTION 'fixture rollback failed';END IF;END $t$;
SELECT 'MANAGED_AUTH_GRANT_BLOCK_AND_NARROW_WRAPPER_RLS_PASS';
