\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_phase_c_fixture' OR current_user<>'fixture_root' THEN RAISE EXCEPTION 'fixture-only data fingerprint';END IF;END $guard$;
CREATE TEMP TABLE workspace_fixture_rows(table_name text PRIMARY KEY,records bigint,digest text);
DO $snapshot$
DECLARE r record;n bigint;d text;
BEGIN
 FOR r IN SELECT n.nspname,c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE c.relkind IN('r','p') AND (n.nspname IN('public','auth','storage') OR starts_with(n.nspname,'ravdic_')) AND n.nspname<>'ravdic_workspace_pilot_private' ORDER BY 1,2 LOOP
  EXECUTE format('SELECT count(*), encode(sha256(convert_to(coalesce(string_agg(to_jsonb(t)::text,E''\\n'' ORDER BY to_jsonb(t)::text),''''),''UTF8'')),''hex'') FROM %I.%I t',r.nspname,r.relname) INTO n,d;
  INSERT INTO workspace_fixture_rows VALUES(r.nspname||'.'||r.relname,n,d);
 END LOOP;
END $snapshot$;
SELECT table_name,records,digest FROM workspace_fixture_rows ORDER BY table_name;
