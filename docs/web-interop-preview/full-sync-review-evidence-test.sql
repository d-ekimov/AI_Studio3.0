\set ON_ERROR_STOP on
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_research_usage_private.tavily_reports) OR has_function_privilege('service_role','public.ravdic_research_tavily_report_v1(uuid,uuid,uuid,text,integer,text,integer)','execute') THEN RAISE EXCEPTION 'Provider reporter enabled';END IF;END $f$;
SELECT 'FULL_SYNC_REVIEW_DEFAULT_DISABLED_PASS';
