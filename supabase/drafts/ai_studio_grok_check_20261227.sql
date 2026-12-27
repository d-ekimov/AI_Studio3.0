CREATE TABLE public.ai_studio_grok_check_20261227 (
 id text PRIMARY KEY CHECK(id='grok-check-20261227-2233'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 completed_at timestamptz,
 results jsonb CHECK(results IS NULL OR jsonb_typeof(results)='object')
);
ALTER TABLE public.ai_studio_grok_check_20261227 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.ai_studio_grok_check_20261227 FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.ai_studio_grok_check_20261227 TO service_role;
