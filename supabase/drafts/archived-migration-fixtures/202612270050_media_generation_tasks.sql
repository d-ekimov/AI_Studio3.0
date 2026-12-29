-- Additive, service-only owner-media dispatch/history. No existing records touched.
CREATE TABLE public.media_generation_tasks (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  id text NOT NULL CHECK(id ~ '^[a-f0-9]{32}$'),
  kind text NOT NULL CHECK(kind IN ('image','video','audio')),
  model_id text NOT NULL,
  mode text NOT NULL,
  prompt text NOT NULL CHECK(length(prompt) BETWEEN 1 AND 6000),
  fingerprint text NOT NULL CHECK(fingerprint ~ '^[a-zA-Z0-9_-]{43}$'),
  status text NOT NULL DEFAULT 'dispatching' CHECK(status IN ('dispatching','processing','unknown','success','error','result_unavailable','archived_unknown')),
  request_id text UNIQUE CHECK(request_id IS NULL OR request_id ~ '^[0-9]{1,32}$'),
  urls jsonb NOT NULL DEFAULT '[]'::jsonb CHECK(jsonb_typeof(urls)='array' AND jsonb_array_length(urls)<=8),
  reported_cost text CHECK(reported_cost IS NULL OR reported_cost ~ '^[0-9]{1,12}(\.[0-9]{1,12})?$'),
  archived boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(user_id,id)
);
CREATE INDEX media_generation_tasks_history_idx ON public.media_generation_tasks(user_id,created_at DESC,id DESC) WHERE NOT archived;
ALTER TABLE public.media_generation_tasks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.media_generation_tasks FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT,UPDATE ON public.media_generation_tasks TO service_role;
CREATE FUNCTION public.media_task_claim(p_user uuid,p_id text,p_kind text,p_model text,p_mode text,p_prompt text,p_fingerprint text)
RETURNS TABLE(claimed boolean)
LANGUAGE plpgsql SET search_path=''
AS $$
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text,4783021));
 IF EXISTS(SELECT 1 FROM public.media_generation_tasks WHERE user_id=p_user AND id=p_id)
 OR EXISTS(SELECT 1 FROM public.media_generation_tasks WHERE user_id=p_user AND NOT archived AND status IN ('dispatching','unknown') AND request_id IS NULL)
 OR (SELECT count(*) FROM public.media_generation_tasks WHERE user_id=p_user AND NOT archived AND status='processing')>=3
 THEN RETURN QUERY SELECT false; RETURN; END IF;
 INSERT INTO public.media_generation_tasks(user_id,id,kind,model_id,mode,prompt,fingerprint)
 VALUES(p_user,p_id,p_kind,p_model,p_mode,p_prompt,p_fingerprint);
 RETURN QUERY SELECT true;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.media_task_claim(uuid,text,text,text,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.media_task_claim(uuid,text,text,text,text,text,text) TO service_role;
CREATE FUNCTION public.media_task_archive(p_user uuid,p_id text,p_reviewed boolean DEFAULT false)
RETURNS boolean
LANGUAGE plpgsql SET search_path=''
AS $$
DECLARE changed integer;
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text,4783021));
 UPDATE public.media_generation_tasks SET archived=true,status=CASE WHEN status IN ('dispatching','unknown') THEN 'archived_unknown' ELSE status END,urls='[]'::jsonb
 WHERE user_id=p_user AND id=p_id AND NOT archived AND (
 status IN ('success','error','result_unavailable') OR
 (p_reviewed AND status IN ('unknown','dispatching') AND request_id IS NULL AND created_at<clock_timestamp()-interval '5 minutes')
 );
 GET DIAGNOSTICS changed=ROW_COUNT;
 RETURN changed=1;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.media_task_archive(uuid,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.media_task_archive(uuid,text,boolean) TO service_role;
