\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_phase_c_fixture' THEN RAISE EXCEPTION 'FIXTURE ONLY';END IF;END $guard$;
BEGIN;
CREATE ROLE fixture_creator NOLOGIN CREATEROLE NOINHERIT NOBYPASSRLS;
GRANT CREATE ON DATABASE ravdic_phase_c_fixture TO fixture_creator;
SET ROLE fixture_creator;
CREATE ROLE fixture_owned_writer NOLOGIN NOINHERIT NOBYPASSRLS;
CREATE SCHEMA fixture_owned_schema;
GRANT USAGE,CREATE ON SCHEMA fixture_owned_schema TO fixture_owned_writer;
CREATE FUNCTION fixture_owned_schema.owner_probe() RETURNS int LANGUAGE sql AS 'SELECT 1';
REVOKE ALL ON FUNCTION fixture_owned_schema.owner_probe() FROM PUBLIC;
DO $t$ BEGIN IF pg_has_role(current_user,'fixture_owned_writer','SET') OR pg_has_role(current_user,'fixture_owned_writer','USAGE') THEN RAISE EXCEPTION 'unexpected default role ability';END IF;END $t$;
GRANT fixture_owned_writer TO fixture_creator WITH SET TRUE, INHERIT FALSE;
ALTER FUNCTION fixture_owned_schema.owner_probe() OWNER TO fixture_owned_writer;
REVOKE CREATE ON SCHEMA fixture_owned_schema FROM fixture_owned_writer;
REVOKE fixture_owned_writer FROM fixture_creator GRANTED BY fixture_creator;
DO $t$ BEGIN
 IF pg_has_role(current_user,'fixture_owned_writer','SET') OR pg_has_role(current_user,'fixture_owned_writer','USAGE') OR EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles g ON g.oid=m.grantor JOIN pg_roles u ON u.oid=m.member JOIN pg_roles r ON r.oid=m.roleid WHERE g.rolname='fixture_creator' AND u.rolname='fixture_creator' AND r.rolname='fixture_owned_writer') THEN RAISE EXCEPTION 'temporary role grant remained';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='fixture_owned_schema' AND p.proname='owner_probe' AND pg_get_userbyid(p.proowner)='fixture_owned_writer') THEN RAISE EXCEPTION 'owner assignment failed';END IF;
END $t$;
RESET ROLE;
ROLLBACK;
DO $t$ BEGIN IF to_regrole('fixture_creator') IS NOT NULL OR to_regrole('fixture_owned_writer') IS NOT NULL OR to_regnamespace('fixture_owned_schema') IS NOT NULL THEN RAISE EXCEPTION 'fixture rollback';END IF;END $t$;
SELECT 'MANAGED_OWN_ROLE_SET_OWNER_REVOKE_PASS';
