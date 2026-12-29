-- Default-disabled native Multi research schema candidate. No fake legacy chat or new budget.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN native_multi_research_ready boolean NOT NULL DEFAULT false;
ALTER TABLE public.research_jobs ADD COLUMN native_multi_round_id uuid REFERENCES public.multi_rounds(id) ON DELETE RESTRICT;
ALTER TABLE public.research_jobs DROP CONSTRAINT research_jobs_check1;
ALTER TABLE public.research_jobs ADD CONSTRAINT research_jobs_check1 CHECK(num_nonnulls(chat_id,multi_chat_id,native_multi_round_id)=1);
CREATE TABLE ravdic_shared_route_private.native_multi_research_bindings(
 user_id uuid NOT NULL REFERENCES auth.users(id),chat_id uuid NOT NULL,branch_id uuid NOT NULL,round_id uuid PRIMARY KEY REFERENCES public.multi_rounds(id) ON DELETE RESTRICT,
 request_id uuid NOT NULL,query_digest bytea NOT NULL,mode text NOT NULL CHECK(mode IN('web','deep')),
 job_id uuid UNIQUE REFERENCES public.research_jobs(id) ON DELETE RESTRICT,UNIQUE(user_id,request_id)
);
ALTER TABLE ravdic_shared_route_private.native_multi_research_bindings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.native_multi_research_bindings FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE public.multi_memory_messages ADD COLUMN research_job_id uuid REFERENCES public.research_jobs(id) ON DELETE RESTRICT,ADD COLUMN citations jsonb NOT NULL DEFAULT '[]';
ALTER TABLE public.multi_memory_messages ADD CONSTRAINT native_multi_citation_shape CHECK(jsonb_typeof(citations)='array' AND jsonb_array_length(citations)<=60 AND (citations='[]'::jsonb OR (role='assistant' AND research_job_id IS NOT NULL)));
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_intent(p_user uuid,p_round uuid,p_request uuid,p_query text,p_mode text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_research_bindings%ROWTYPE;ready boolean;BEGIN
 SELECT native_multi_research_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR p_user IS NULL OR p_round IS NULL OR p_request IS NULL OR p_query IS NULL OR length(btrim(p_query)) NOT BETWEEN 1 AND 500 OR p_mode IS NULL OR p_mode NOT IN('web','deep') THEN RETURN false;END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_research_bindings WHERE user_id=p_user AND round_id=p_round AND request_id=p_request FOR UPDATE;
 IF NOT FOUND OR b.query_digest IS DISTINCT FROM sha256(convert_to(btrim(p_query),'UTF8')) OR b.mode IS DISTINCT FROM p_mode THEN RETURN false;END IF;
 RETURN EXISTS(SELECT 1 FROM public.multi_rounds r JOIN public.multi_memory_chats c ON c.id=r.chat_id AND c.user_id=r.user_id JOIN public.multi_memory_branches br ON br.id=r.branch_id AND br.user_id=r.user_id AND br.chat_id=r.chat_id WHERE r.id=p_round AND r.user_id=p_user AND r.chat_id=b.chat_id AND r.branch_id=b.branch_id AND r.status='ready' AND r.plan->>'researchMode'=p_mode);
END $f$;
CREATE FUNCTION ravdic_shared_route_private.native_multi_research_bind_job(p_user uuid,p_round uuid,p_request uuid,p_job uuid,p_query text,p_mode text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.native_multi_research_bindings%ROWTYPE;BEGIN
 IF NOT ravdic_shared_route_private.native_multi_research_intent(p_user,p_round,p_request,p_query,p_mode) THEN RETURN false;END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.native_multi_research_bindings WHERE user_id=p_user AND round_id=p_round AND request_id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.research_jobs j WHERE j.id=p_job AND j.user_id=p_user AND j.native_multi_round_id=p_round AND j.chat_id IS NULL AND j.multi_chat_id IS NULL AND j.request_id=p_request AND j.query=btrim(p_query) AND j.mode=p_mode) THEN RETURN false;END IF;
 IF b.job_id=p_job THEN RETURN true;END IF;
 IF b.job_id IS NOT NULL THEN RETURN false;END IF;
 UPDATE ravdic_shared_route_private.native_multi_research_bindings SET job_id=p_job WHERE user_id=p_user AND round_id=p_round AND request_id=p_request;
 RETURN FOUND;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.native_multi_research_intent(uuid,uuid,uuid,text,text),ravdic_shared_route_private.native_multi_research_bind_job(uuid,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
