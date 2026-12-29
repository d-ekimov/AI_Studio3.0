-- Rollback-only candidate. Depends on verified shared account/session gate and existing
-- RAVDIC billing ledger. Does not create a wallet, tariff, service, provider, or enable spending.
BEGIN;
CREATE SCHEMA ravdic_quick_chat_private;
REVOKE ALL ON SCHEMA ravdic_quick_chat_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ravdic_quick_chat_private.control(singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),enabled boolean NOT NULL DEFAULT false);
INSERT INTO ravdic_quick_chat_private.control DEFAULT VALUES;
CREATE TABLE ravdic_quick_chat_private.model_proofs(
 model_id text PRIMARY KEY CHECK(model_id~'^[a-z0-9][a-z0-9-]{0,80}$'),service_id uuid NOT NULL REFERENCES public.ravdic_billing_services(service_id),route text NOT NULL CHECK(length(route) BETWEEN 1 AND 100),
 max_input_bytes int NOT NULL CHECK(max_input_bytes BETWEEN 1 AND 24000),max_input_tokens int NOT NULL CHECK(max_input_tokens BETWEEN 1 AND 100000),max_tokens int NOT NULL CHECK(max_tokens BETWEEN 1 AND 2048),
 input_limit_unit text NOT NULL CHECK(input_limit_unit~'^[a-z0-9_]{1,80}$'),output_limit_unit text NOT NULL CHECK(output_limit_unit~'^[a-z0-9_]{1,80}$' AND output_limit_unit<>input_limit_unit),
 price_ids jsonb NOT NULL CHECK(jsonb_typeof(price_ids)='object'),max_quantities jsonb NOT NULL CHECK(jsonb_typeof(max_quantities)='object'),
 evidence_hash text NOT NULL CHECK(evidence_hash~'^[0-9a-f]{64}$'),verified_until timestamptz NOT NULL,enabled boolean NOT NULL DEFAULT false
);
CREATE TABLE ravdic_quick_chat_private.attempts(
 owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,client_request uuid NOT NULL,session_id uuid NOT NULL,aal text NOT NULL,model_id text NOT NULL,route text NOT NULL,
 fingerprint text NOT NULL CHECK(fingerprint~'^[0-9a-f]{64}$'),claim_id uuid NOT NULL UNIQUE,usage_request uuid NOT NULL UNIQUE REFERENCES public.ravdic_usage_requests(request_id),hold_id uuid NOT NULL UNIQUE REFERENCES public.ravdic_wallet_holds(hold_id),
 price_ids jsonb NOT NULL,max_quantities jsonb NOT NULL,proof_hash text NOT NULL,quote_minor bigint NOT NULL CHECK(quote_minor>0),max_tokens int NOT NULL,
 state text NOT NULL CHECK(state IN ('reserved','dispatching','unknown','settled')),created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(owner_id,client_request)
);
-- Independent provider reconciliation input, deliberately has no public or service writer.
-- A future separately reviewed verifier must bind actual provider billing/history, NOT just a
-- streamed usage tuple, to the exact held usage request and every priced category.
CREATE TABLE ravdic_quick_chat_private.verified_receipts(
 usage_request uuid PRIMARY KEY REFERENCES public.ravdic_usage_requests(request_id),
 provider_id text NOT NULL UNIQUE CHECK(length(provider_id) BETWEEN 1 AND 160),stream_usage_hash text NOT NULL CHECK(stream_usage_hash~'^[0-9a-f]{64}$'),
 quantities jsonb NOT NULL CHECK(jsonb_typeof(quantities)='object'),evidence_hash text NOT NULL CHECK(evidence_hash~'^[0-9a-f]{64}$'),verified_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE ravdic_quick_chat_private.control ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_quick_chat_private.model_proofs ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_quick_chat_private.attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_quick_chat_private.verified_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_quick_chat_private FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ravdic_quick_chat_private.current_prices(p_service uuid,p_at timestamptz) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce(jsonb_object_agg(unit_key,price_id),'{}'::jsonb) FROM (
 SELECT DISTINCT ON(unit_key) unit_key,price_id FROM public.ravdic_service_prices
 WHERE service_id=p_service AND currency_code='RUB' AND effective_from<=p_at ORDER BY unit_key,effective_from DESC,price_id DESC) s
$f$;
CREATE FUNCTION ravdic_quick_chat_private.proof_valid(p ravdic_quick_chat_private.model_proofs) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce(p.enabled AND p.verified_until>clock_timestamp() AND p.price_ids<>'{}'::jsonb
 AND p.price_ids=ravdic_quick_chat_private.current_prices(p.service_id,clock_timestamp())
 AND (SELECT count(*) FROM jsonb_object_keys(p.price_ids)) BETWEEN 1 AND 20
 AND (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p.price_ids) k)=(SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p.max_quantities) k)
 AND NOT EXISTS(SELECT 1 FROM jsonb_each(p.max_quantities) j WHERE jsonb_typeof(j.value)<>'number' OR j.value#>>'{}' !~ '^[0-9]{1,9}$')
 AND p.max_quantities?p.input_limit_unit AND p.max_quantities?p.output_limit_unit
 AND (p.max_quantities->>p.input_limit_unit)::numeric>=p.max_input_tokens AND (p.max_quantities->>p.output_limit_unit)::numeric>=p.max_tokens
 AND EXISTS(SELECT 1 FROM public.ravdic_billing_services s WHERE s.service_id=p.service_id AND s.product_key='ai_studio' AND s.provider_key='genapi' AND s.model_key=p.model_id AND s.is_enabled)
 AND EXISTS(SELECT 1 FROM public.ravdic_currencies c WHERE c.currency_code='RUB' AND c.is_enabled AND c.spending_enabled)
 AND EXISTS(SELECT 1 FROM ravdic_quick_chat_private.control WHERE singleton AND enabled),false)
$f$;
CREATE FUNCTION public.ai_quick_chat_current_v1(p_owner uuid,p_session uuid,p_aal text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 RETURN true;
EXCEPTION WHEN insufficient_privilege THEN RETURN false;
END $f$;
CREATE FUNCTION public.ai_quick_chat_capability_v1(p_owner uuid,p_session uuid,p_aal text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE ids jsonb;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF NOT public.ravdic_user_has_product_access(p_owner,'ai_studio') OR public.ravdic_check_wallet_restriction(p_owner,'RUB','spending') THEN RETURN jsonb_build_object('enabled',false,'billingReady',false,'streamReady',false,'modelIds','[]'::jsonb);END IF;
 SELECT coalesce(jsonb_agg(model_id ORDER BY model_id),'[]'::jsonb) INTO ids FROM ravdic_quick_chat_private.model_proofs p WHERE ravdic_quick_chat_private.proof_valid(p);
 RETURN jsonb_build_object('enabled',jsonb_array_length(ids)>0,'billingReady',jsonb_array_length(ids)>0,'streamReady',jsonb_array_length(ids)>0,'modelIds',ids);
END $f$;
CREATE FUNCTION public.ai_quick_chat_reserve_v1(p_owner uuid,p_session uuid,p_aal text,p_request uuid,p_model text,p_route text,p_fingerprint text,p_input_bytes int) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE p ravdic_quick_chat_private.model_proofs%ROWTYPE;a ravdic_quick_chat_private.attempts%ROWTYPE;u uuid;h uuid;cl uuid;amount numeric;atoms numeric:=0;unit record;calc record;factor numeric;actual jsonb;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF p_request IS NULL OR p_fingerprint IS NULL OR p_fingerprint!~'^[0-9a-f]{64}$' OR p_input_bytes IS NULL OR p_input_bytes<1 THEN RETURN jsonb_build_object('state','denied');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('quick:'||p_owner||':'||p_request,0));
 SELECT * INTO a FROM ravdic_quick_chat_private.attempts WHERE owner_id=p_owner AND client_request=p_request;
 IF FOUND THEN RETURN jsonb_build_object('state',CASE WHEN a.fingerprint=p_fingerprint AND a.model_id=p_model AND a.route=p_route THEN a.state ELSE 'request_conflict' END);END IF;
 SELECT * INTO p FROM ravdic_quick_chat_private.model_proofs WHERE model_id=p_model FOR SHARE;
 IF NOT FOUND OR NOT ravdic_quick_chat_private.proof_valid(p) OR p.route IS DISTINCT FROM p_route OR p_input_bytes>p.max_input_bytes OR NOT public.ravdic_user_has_product_access(p_owner,'ai_studio') OR public.ravdic_check_wallet_restriction(p_owner,'RUB','spending') THEN RETURN jsonb_build_object('state','denied');END IF;
 -- Price snapshot proof is independent of request and contains maximum quantities for every
 -- verified billable category; neither client nor model chooses limits or reserve amount.
 FOR unit IN SELECT key,value#>>'{}' AS quantity FROM jsonb_each(p.max_quantities) LOOP
  SELECT * INTO calc FROM public.ravdic_calculate_service_price((p.price_ids->>unit.key)::uuid,unit.quantity::bigint);
  IF NOT FOUND OR calc.currency_code<>'RUB' OR calc.denominator<=0 OR mod(1000000000::numeric,calc.denominator::numeric)<>0 OR calc.total_numerator<0 THEN RAISE EXCEPTION 'Invalid verified price' USING ERRCODE='42501';END IF;
  atoms:=atoms+calc.total_numerator*div(1000000000::numeric,calc.denominator::numeric);
 END LOOP;
 factor:=public.ravdic_minor_factor_atoms('RUB');
 IF factor IS NULL OR factor<=0 THEN RAISE EXCEPTION 'Invalid currency factor' USING ERRCODE='42501';END IF;
 amount:=greatest(1,ceil(atoms/factor));
 IF amount>9223372036854775807::numeric THEN RAISE EXCEPTION 'Invalid quote' USING ERRCODE='42501';END IF;
 BEGIN
  u:=public.ravdic_create_usage_request(p_owner,p.service_id,'RUB','quick:'||p_owner||':'||p_request);
  SELECT coalesce(jsonb_object_agg(unit_key,price_id),'{}'::jsonb) INTO actual FROM public.ravdic_usage_request_prices WHERE request_id=u;
  IF actual IS DISTINCT FROM p.price_ids THEN RAISE EXCEPTION 'Price snapshot changed' USING ERRCODE='42501';END IF;
  h:=public.ravdic_reserve_usage_request(u,amount::bigint,clock_timestamp()+interval '10 minutes');
  IF h IS NULL THEN RAISE EXCEPTION 'Reserve unavailable' USING ERRCODE='42501';END IF;
 EXCEPTION WHEN SQLSTATE '22023' THEN
  IF SQLERRM IN ('Insufficient available balance','Wallet unavailable') THEN RETURN jsonb_build_object('state','balance');END IF;
  RAISE;
 END;
 cl:=gen_random_uuid();
 INSERT INTO ravdic_quick_chat_private.attempts(owner_id,client_request,session_id,aal,model_id,route,fingerprint,claim_id,usage_request,hold_id,price_ids,max_quantities,proof_hash,quote_minor,max_tokens,state)
 VALUES(p_owner,p_request,p_session,p_aal,p_model,p_route,p_fingerprint,cl,u,h,p.price_ids,p.max_quantities,p.evidence_hash,amount::bigint,p.max_tokens,'reserved');
 RETURN jsonb_build_object('state','admitted','claimId',cl,'holdId',h,'route',p.route,'maxTokens',p.max_tokens);
END $f$;
CREATE FUNCTION public.ai_quick_chat_mark_dispatch_v1(p_owner uuid,p_session uuid,p_aal text,p_request uuid,p_claim uuid,p_hold uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_quick_chat_private.attempts%ROWTYPE;p ravdic_quick_chat_private.model_proofs%ROWTYPE;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT * INTO a FROM ravdic_quick_chat_private.attempts WHERE owner_id=p_owner AND client_request=p_request FOR UPDATE;
 IF NOT FOUND OR a.session_id IS DISTINCT FROM p_session OR a.aal IS DISTINCT FROM p_aal OR a.claim_id IS DISTINCT FROM p_claim OR a.hold_id IS DISTINCT FROM p_hold OR a.state<>'reserved' THEN RETURN jsonb_build_object('state','denied');END IF;
 SELECT * INTO p FROM ravdic_quick_chat_private.model_proofs WHERE model_id=a.model_id FOR SHARE;
 IF NOT FOUND OR NOT ravdic_quick_chat_private.proof_valid(p) OR p.evidence_hash IS DISTINCT FROM a.proof_hash OR p.price_ids IS DISTINCT FROM a.price_ids OR p.max_quantities IS DISTINCT FROM a.max_quantities OR p.route IS DISTINCT FROM a.route OR p.max_tokens IS DISTINCT FROM a.max_tokens THEN RETURN jsonb_build_object('state','denied');END IF;
 IF public.ravdic_begin_usage_execution(a.usage_request) IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','unknown');END IF;
 UPDATE ravdic_quick_chat_private.attempts SET state='dispatching' WHERE owner_id=p_owner AND client_request=p_request;
 RETURN jsonb_build_object('state','dispatching');
END $f$;
CREATE FUNCTION public.ai_quick_chat_unknown_v1(p_owner uuid,p_request uuid,p_claim uuid,p_hold uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 UPDATE ravdic_quick_chat_private.attempts SET state='unknown' WHERE owner_id=p_owner AND client_request=p_request AND claim_id=p_claim AND hold_id=p_hold AND state='dispatching';
 RETURN FOUND;
END $f$;
-- Settlement remains possible after logout. Binding is the held, server-only usage identity,
-- not the current caller session. There is NO writer for verified_receipts in this draft.
CREATE FUNCTION public.ai_quick_chat_settle_v1(p_owner uuid,p_request uuid,p_claim uuid,p_hold uuid,p_provider_id text,p_stream_usage_hash text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a ravdic_quick_chat_private.attempts%ROWTYPE;r ravdic_quick_chat_private.verified_receipts%ROWTYPE;u record;quantity bigint;amount bigint;BEGIN
 SELECT * INTO a FROM ravdic_quick_chat_private.attempts WHERE owner_id=p_owner AND client_request=p_request AND claim_id=p_claim AND hold_id=p_hold FOR UPDATE;
 IF NOT FOUND OR a.state NOT IN ('dispatching','unknown','settled') THEN RETURN jsonb_build_object('state','denied');END IF;
 SELECT * INTO r FROM ravdic_quick_chat_private.verified_receipts WHERE usage_request=a.usage_request FOR SHARE;
 IF NOT FOUND OR r.provider_id IS DISTINCT FROM p_provider_id OR r.stream_usage_hash IS DISTINCT FROM p_stream_usage_hash OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(r.quantities) k) IS DISTINCT FROM (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(a.price_ids) k)
 OR EXISTS(SELECT 1 FROM jsonb_each(r.quantities) j WHERE jsonb_typeof(j.value)<>'number' OR j.value#>>'{}'!~'^[0-9]{1,9}$' OR (j.value#>>'{}')::numeric>(a.max_quantities->>j.key)::numeric) THEN RETURN jsonb_build_object('state','unknown');END IF;
 IF a.state='settled' THEN
  IF EXISTS(SELECT 1 FROM public.ravdic_usage_settlements WHERE request_id=a.usage_request AND user_id=p_owner AND hold_id=p_hold) THEN RETURN jsonb_build_object('state','settled','receiptId',a.usage_request);END IF;
  RETURN jsonb_build_object('state','unknown');
 END IF;
 FOR u IN SELECT key,value#>>'{}' AS value FROM jsonb_each(r.quantities) LOOP
  quantity:=u.value::bigint;PERFORM public.ravdic_record_usage_item(a.usage_request,u.key,quantity);
 END LOOP;
 -- If settlement fails after actual usage, preserve exact recorded items and protected hold
 -- for reconciliation. Never automatically cancel or release an executed request.
 BEGIN
  amount:=public.ravdic_complete_usage_request(a.usage_request);
  IF amount IS NULL OR amount<0 OR amount>a.quote_minor OR NOT EXISTS(SELECT 1 FROM public.ravdic_usage_settlements WHERE request_id=a.usage_request AND user_id=p_owner AND hold_id=p_hold AND amount_minor=amount) THEN RAISE EXCEPTION 'Settlement unconfirmed' USING ERRCODE='42501';END IF;
 EXCEPTION WHEN OTHERS THEN
  UPDATE ravdic_quick_chat_private.attempts SET state='unknown' WHERE owner_id=p_owner AND client_request=p_request;
  RETURN jsonb_build_object('state','unknown');
 END;
 UPDATE ravdic_quick_chat_private.attempts SET state='settled' WHERE owner_id=p_owner AND client_request=p_request;
 RETURN jsonb_build_object('state','settled','receiptId',a.usage_request);
END $f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_quick_chat_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ai_quick_chat_current_v1(uuid,uuid,text),public.ai_quick_chat_capability_v1(uuid,uuid,text),public.ai_quick_chat_reserve_v1(uuid,uuid,text,uuid,text,text,text,int),public.ai_quick_chat_mark_dispatch_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_quick_chat_unknown_v1(uuid,uuid,uuid,uuid),public.ai_quick_chat_settle_v1(uuid,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
-- Future service-role execution only after reviewed installation. No receipt writer/no proof rows.
ROLLBACK;
