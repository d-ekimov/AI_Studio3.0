-- PRODUCTION-SHAPED DRAFT only. Apply after shared-route-fence-candidate.sql in disposable DB.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control DROP CONSTRAINT control_mode_check;
ALTER TABLE ravdic_shared_route_private.control ADD CHECK(mode IN('disabled','draining','pilot'));
-- While draining, old client writes are still allowed so their in-flight replies can persist.
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.is_sealed(p_owner uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE m text;
BEGIN
 SELECT mode INTO STRICT m FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF m<>'pilot' OR p_owner IS NULL THEN RETURN false; END IF;
 RETURN EXISTS (SELECT 1 FROM ravdic_shared_route_private.pilot_accounts WHERE user_id=p_owner);
END $f$;
CREATE TABLE ravdic_shared_route_private.legacy_dispatches (
 attempt uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 state text NOT NULL CHECK(state IN('running','response_ready','unknown')), started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 finished_at timestamptz, CHECK((state='running')=(finished_at IS NULL))
);
ALTER TABLE ravdic_shared_route_private.legacy_dispatches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.legacy_dispatches FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
CREATE INDEX legacy_dispatch_owner_state_idx ON ravdic_shared_route_private.legacy_dispatches(user_id,state);
CREATE FUNCTION public.ai_shared_legacy_dispatch_begin_v2(p_owner uuid,p_attempt uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE m text;
BEGIN
 IF p_owner IS NULL OR p_attempt IS NULL OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p_owner) THEN RETURN jsonb_build_object('state','denied'); END IF;
 SELECT mode INTO STRICT m FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF m IN('draining','pilot') AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.pilot_accounts WHERE user_id=p_owner) THEN RETURN jsonb_build_object('state','sealed'); END IF;
 INSERT INTO ravdic_shared_route_private.legacy_dispatches(attempt,user_id,state) VALUES(p_attempt,p_owner,'running') ON CONFLICT(attempt) DO NOTHING;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','duplicate'); END IF;
 RETURN jsonb_build_object('state','admitted','attempt',p_attempt);
END $f$;
CREATE FUNCTION public.ai_shared_legacy_dispatch_finish_v2(p_owner uuid,p_attempt uuid,p_outcome text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE s text;
BEGIN
 IF p_outcome IS NULL OR p_outcome NOT IN('response_ready','unknown') THEN RETURN jsonb_build_object('state','denied'); END IF;
 SELECT state INTO s FROM ravdic_shared_route_private.legacy_dispatches WHERE attempt=p_attempt AND user_id=p_owner FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','denied'); END IF;
 IF s=p_outcome THEN RETURN jsonb_build_object('state','recorded'); END IF;
 IF s<>'running' THEN RETURN jsonb_build_object('state','conflict'); END IF;
 UPDATE ravdic_shared_route_private.legacy_dispatches SET state=p_outcome,finished_at=clock_timestamp() WHERE attempt=p_attempt AND user_id=p_owner;
 RETURN jsonb_build_object('state','recorded');
END $f$;
CREATE FUNCTION public.ai_shared_legacy_dispatch_drain_status_v2(p_owner uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT jsonb_build_object('running',count(*) FILTER(WHERE state='running'),'unknown',count(*) FILTER(WHERE state='unknown'),
 'response_ready',count(*) FILTER(WHERE state='response_ready'),'activation_ready',false)
 FROM ravdic_shared_route_private.legacy_dispatches WHERE user_id=p_owner
$f$;
REVOKE ALL ON FUNCTION public.ai_shared_legacy_dispatch_begin_v2(uuid,uuid),public.ai_shared_legacy_dispatch_finish_v2(uuid,uuid,text),public.ai_shared_legacy_dispatch_drain_status_v2(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_legacy_dispatch_begin_v2(uuid,uuid),public.ai_shared_legacy_dispatch_finish_v2(uuid,uuid,text),public.ai_shared_legacy_dispatch_drain_status_v2(uuid) TO service_role;
COMMIT;
