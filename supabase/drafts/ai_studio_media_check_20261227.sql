CREATE TABLE public.ai_studio_media_check_20261227 (
 id text PRIMARY KEY CHECK(id IN ('media-check-20261227-2253','11111111111111111111111111111111','22222222222222222222222222222222','33333333333333333333333333333333','44444444444444444444444444444444')),
 record jsonb NOT NULL CHECK(jsonb_typeof(record)='object'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE public.ai_studio_media_check_20261227 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.ai_studio_media_check_20261227 FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.ai_studio_media_check_20261227 TO service_role;
