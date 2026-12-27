-- Synthetic account verification metadata only; never production.
DO $$ BEGIN IF current_database()<>'sync_fixture' THEN RAISE EXCEPTION 'fixture only';END IF;END $$;
ALTER TABLE auth.users ADD COLUMN is_anonymous boolean DEFAULT false, ADD COLUMN email_confirmed_at timestamptz, ADD COLUMN phone_confirmed_at timestamptz;
UPDATE auth.users SET email_confirmed_at=clock_timestamp();
CREATE TABLE auth.mfa_factors(user_id uuid,id uuid DEFAULT gen_random_uuid(),status text);
INSERT INTO auth.mfa_factors(user_id,status) VALUES('22222222-2222-4222-8222-222222222222','verified');
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}'::jsonb) $$;
GRANT EXECUTE ON FUNCTION auth.jwt() TO authenticated;
CREATE SCHEMA IF NOT EXISTS storage;
CREATE TABLE IF NOT EXISTS storage.objects(bucket_id text NOT NULL,name text NOT NULL);
