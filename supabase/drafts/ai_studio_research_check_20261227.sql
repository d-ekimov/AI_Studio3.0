CREATE TABLE public.ai_studio_research_check_20261227 (
 id text PRIMARY KEY CHECK(id IN ('research-check-20261227-2331','web','deep') OR id ~ '^(web|deep):(plan|analyse|search:[0-3]|extract:(0|5)|answer:draft|answer:verify)$'),
 record jsonb NOT NULL CHECK(jsonb_typeof(record)='object'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE public.ai_studio_research_check_20261227 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.ai_studio_research_check_20261227 FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT,UPDATE ON TABLE public.ai_studio_research_check_20261227 TO service_role;
