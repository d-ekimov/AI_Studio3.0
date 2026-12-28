\set ON_ERROR_STOP on
DO $g$ BEGIN IF current_database()<>'ravdic_multi_delete_audit_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'Disposable local fixture required';END IF;END $g$;
-- Synthetic audit store mirrors the existing finance audit routine contract, no app/provider records.
CREATE TABLE public.ravdic_audit_log(event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),actor_user_id uuid,action_key text NOT NULL,target_type text NOT NULL,target_id text,event_status text NOT NULL DEFAULT 'success',details jsonb NOT NULL DEFAULT '{}'::jsonb,created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.ravdic_audit_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ravdic_audit_log FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ravdic_write_audit_event(p_actor_user_id uuid,p_action_key text,p_target_type text,p_target_id text DEFAULT NULL,p_event_status text DEFAULT 'success',p_details jsonb DEFAULT '{}'::jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE v_id uuid;BEGIN INSERT INTO public.ravdic_audit_log(actor_user_id,action_key,target_type,target_id,event_status,details) VALUES(p_actor_user_id,p_action_key,p_target_type,p_target_id,p_event_status,p_details) RETURNING event_id INTO v_id;RETURN v_id;END $f$;
REVOKE ALL ON FUNCTION public.ravdic_write_audit_event(uuid,text,text,text,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
