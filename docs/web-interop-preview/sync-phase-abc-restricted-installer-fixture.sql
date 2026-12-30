\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_phase_c_fixture' OR current_user<>'fixture_root' THEN RAISE EXCEPTION 'fixture root only';END IF;END $guard$;
CREATE ROLE postgres LOGIN CREATEROLE INHERIT BYPASSRLS NOSUPERUSER PASSWORD 'local_fixture_only';
CREATE ROLE fixture_managed_auth NOLOGIN;
GRANT CREATE ON DATABASE ravdic_phase_c_fixture TO postgres;
ALTER SCHEMA public OWNER TO postgres;
ALTER SCHEMA ravdic_legacy_envelope_private OWNER TO postgres;
-- Native fixture simulates Storage policy-management capability by owning
-- Storage relations with the installer. This is NOT a hosted-hook test.
ALTER SCHEMA storage OWNER TO postgres;
ALTER SCHEMA auth OWNER TO fixture_managed_auth;
DO $t$
DECLARE item record; target text;
BEGIN
 FOR item IN SELECT n.nspname,c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN('public','ravdic_legacy_envelope_private','storage','auth') AND c.relkind='r' LOOP
  target:=CASE WHEN item.nspname='auth' THEN 'fixture_managed_auth' ELSE 'postgres' END;
  EXECUTE format('ALTER TABLE %I.%I OWNER TO %I',item.nspname,item.relname,target);
 END LOOP;
 FOR item IN SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN('public','ravdic_legacy_envelope_private','auth') LOOP
  target:=CASE WHEN item.nspname='auth' THEN 'fixture_managed_auth' ELSE 'postgres' END;
  EXECUTE format('ALTER FUNCTION %I.%I(%s) OWNER TO %I',item.nspname,item.proname,item.args,target);
 END LOOP;
END $t$;
REVOKE ALL ON SCHEMA auth FROM PUBLIC;
GRANT USAGE ON SCHEMA auth TO postgres,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO PUBLIC;
GRANT SELECT,REFERENCES ON TABLE auth.users TO postgres;
GRANT SELECT ON TABLE auth.sessions,auth.mfa_factors TO postgres;
DO $t$ BEGIN IF (SELECT rolsuper FROM pg_roles WHERE rolname='postgres') OR NOT (SELECT rolcreaterole FROM pg_roles WHERE rolname='postgres') OR has_schema_privilege('postgres','auth','USAGE WITH GRANT OPTION') OR has_function_privilege('postgres','auth.uid()','EXECUTE WITH GRANT OPTION') THEN RAISE EXCEPTION 'restricted setup mismatch';END IF;END $t$;
