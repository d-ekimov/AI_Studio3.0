\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE TABLE public.research_jobs(id uuid PRIMARY KEY,user_id uuid NOT NULL,mode text NOT NULL);
CREATE TABLE public.research_calls(id uuid PRIMARY KEY,job_id uuid REFERENCES public.research_jobs(id) ON DELETE SET NULL,user_id uuid NOT NULL,step_key text NOT NULL,reserved integer NOT NULL,actual numeric,status text NOT NULL);
\ir tavily-usage-evidence-fixture.sql
GRANT EXECUTE ON FUNCTION public.ravdic_research_tavily_report_v1(uuid,uuid,uuid,text,integer,text,integer) TO service_role;
INSERT INTO public.research_jobs VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','deep');
INSERT INTO public.research_calls VALUES
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','search:0',2,NULL,'requested'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','extract:0',1,NULL,'requested'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb3','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','search:1',2,NULL,'requested'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb4','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','extract:5',1,NULL,'requested');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';j uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';r jsonb;BEGIN
 r:=public.ravdic_research_tavily_report_v1(a,j,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','search',2,'fixture-search',2);IF r->>'state'<>'saved' OR r->>'evidenceState'<>'reported_unreconciled' THEN RAISE EXCEPTION 'reported %',r;END IF;
 IF public.ravdic_research_tavily_report_v1(a,j,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','search',2,'fixture-search',2)->>'state'<>'replayed' THEN RAISE EXCEPTION 'replay';END IF;
 IF public.ravdic_research_tavily_report_v1(a,j,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','search',2,'fixture-search',1)->>'state'<>'receipt_conflict' THEN RAISE EXCEPTION 'changed receipt';END IF;
 r:=public.ravdic_research_tavily_report_v1(a,j,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb2','extract',1,'fixture-extract',0);IF r->>'evidenceState'<>'reported_unreconciled' THEN RAISE EXCEPTION 'valid zero extract %',r;END IF;
 IF public.ravdic_research_tavily_report_v1(a,j,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb3','search',2,'fixture-search',2)->>'state'<>'receipt_conflict' THEN RAISE EXCEPTION 'duplicate provider ref';END IF;
 r:=public.ravdic_research_tavily_report_v1(a,j,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb3','search',2,'fixture-over',3);IF r->>'evidenceState'<>'over_limit' THEN RAISE EXCEPTION 'over limit %',r;END IF;
 r:=public.ravdic_research_tavily_report_v1(a,j,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb4','extract',1,NULL,NULL);IF r->>'evidenceState'<>'missing_both' THEN RAISE EXCEPTION 'unknown %',r;END IF;
 IF public.ravdic_research_tavily_report_v1('22222222-2222-4222-8222-222222222222',j,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','search',2,'foreign',2)->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign scope';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM public.research_calls WHERE actual IS NOT NULL OR status<>'requested') THEN RAISE EXCEPTION 'legacy financial fields changed';END IF;IF has_function_privilege('authenticated','public.ravdic_research_tavily_report_v1(uuid,uuid,uuid,text,integer,text,integer)','execute') THEN RAISE EXCEPTION 'user grant';END IF;END $f$;
SELECT 'TAVILY_REPORTED_USAGE_PASS' result;
