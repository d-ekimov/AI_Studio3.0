-- PRODUCTION-SHAPED DRAFT only. Temporary text retains no prompt, transcript, or answer.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN temp_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_shared_route_private.temporary_attempts(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,request_id uuid NOT NULL,claim_id uuid NOT NULL UNIQUE,
 fingerprint bytea NOT NULL CHECK(octet_length(fingerprint)=32),state text NOT NULL CHECK(state IN('claimed','response_ready','unknown')),created_at timestamptz NOT NULL DEFAULT clock_timestamp(),finished_at timestamptz,
 PRIMARY KEY(user_id,request_id)
);
ALTER TABLE ravdic_shared_route_private.temporary_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.temporary_attempts FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ai_shared_temporary_claim_v2(p_owner uuid,p_session uuid,p_aal text,p_request uuid,p_fingerprint text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.temporary_attempts%ROWTYPE;ready boolean;cl uuid;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT temp_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR p_request IS NULL OR p_fingerprint IS NULL OR p_fingerprint!~'^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('state','denied');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.temporary_attempts WHERE user_id=p_owner AND request_id=p_request;
 IF FOUND THEN IF t.fingerprint=decode(p_fingerprint,'hex') THEN RETURN jsonb_build_object('state',t.state);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 cl:=gen_random_uuid();INSERT INTO ravdic_shared_route_private.temporary_attempts(user_id,request_id,claim_id,fingerprint,state) VALUES(p_owner,p_request,cl,decode(p_fingerprint,'hex'),'claimed');RETURN jsonb_build_object('state','admitted','claim',cl);
END $f$;
CREATE FUNCTION public.ai_shared_temporary_finish_v2(p_owner uuid,p_request uuid,p_claim uuid,p_outcome text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.temporary_attempts%ROWTYPE;
BEGIN
 IF p_outcome IS NULL OR p_outcome NOT IN('response_ready','unknown') THEN RETURN jsonb_build_object('state','invalid');END IF;
 SELECT * INTO t FROM ravdic_shared_route_private.temporary_attempts WHERE user_id=p_owner AND request_id=p_request AND claim_id=p_claim FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state=p_outcome THEN RETURN jsonb_build_object('state','recorded');END IF;
 IF t.state<>'claimed' THEN RETURN jsonb_build_object('state','conflict');END IF;
 UPDATE ravdic_shared_route_private.temporary_attempts SET state=p_outcome,finished_at=clock_timestamp() WHERE user_id=p_owner AND request_id=p_request;
 RETURN jsonb_build_object('state','recorded');
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_temporary_claim_v2(uuid,uuid,text,uuid,text),public.ai_shared_temporary_finish_v2(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_temporary_claim_v2(uuid,uuid,text,uuid,text),public.ai_shared_temporary_finish_v2(uuid,uuid,uuid,text) TO service_role;
COMMIT;
