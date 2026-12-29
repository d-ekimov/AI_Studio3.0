\set ON_ERROR_STOP on
-- Isolated synthetic counterparts of existing finance interfaces; no production function source.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
INSERT INTO auth.users VALUES('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
CREATE SCHEMA ravdic_shared_route_private;
CREATE FUNCTION ravdic_shared_route_private.assert_service_claim_owner(u uuid,s uuid,a text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER AS $f$
BEGIN IF (u,s,a) NOT IN (('11111111-1111-4111-8111-111111111111'::uuid,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1'::uuid,'aal2'),('22222222-2222-4222-8222-222222222222'::uuid,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2'::uuid,'aal2')) THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501';END IF;END $f$;
CREATE TABLE public.ravdic_billing_services(service_id uuid PRIMARY KEY,product_key text,provider_key text,model_key text,is_enabled boolean);
CREATE TABLE public.ravdic_currencies(currency_code text PRIMARY KEY,is_enabled boolean,spending_enabled boolean);
INSERT INTO public.ravdic_currencies VALUES('RUB',false,false);
CREATE TABLE public.ravdic_service_prices(price_id uuid PRIMARY KEY,service_id uuid,currency_code text,unit_key text,effective_from timestamptz,rate bigint);
CREATE TABLE public.ravdic_usage_requests(request_id uuid PRIMARY KEY,user_id uuid,service_id uuid,currency_code text,idempotency_key text UNIQUE);
CREATE TABLE public.ravdic_usage_request_prices(request_id uuid,unit_key text,price_id uuid,PRIMARY KEY(request_id,unit_key));
CREATE TABLE public.ravdic_wallets(user_id uuid PRIMARY KEY,balance bigint,reserved bigint DEFAULT 0);
CREATE TABLE public.ravdic_wallet_holds(hold_id uuid PRIMARY KEY,user_id uuid,amount bigint,status text,expires_at timestamptz);
CREATE TABLE public.ravdic_usage_reservations(request_id uuid PRIMARY KEY,hold_id uuid);
CREATE TABLE public.ravdic_usage_executions(request_id uuid PRIMARY KEY);
CREATE TABLE public.ravdic_usage_items(request_id uuid,unit_key text,quantity bigint,PRIMARY KEY(request_id,unit_key));
CREATE TABLE public.ravdic_usage_settlements(request_id uuid PRIMARY KEY,user_id uuid,hold_id uuid,amount_minor bigint);
CREATE FUNCTION public.ravdic_user_has_product_access(u uuid,p text) RETURNS boolean LANGUAGE sql AS $f$ SELECT EXISTS(SELECT 1 FROM auth.users WHERE id=u) AND p='ai_studio' $f$;
CREATE FUNCTION public.ravdic_check_wallet_restriction(u uuid,c text,o text) RETURNS boolean LANGUAGE sql AS $f$ SELECT false $f$;
CREATE FUNCTION public.ravdic_minor_factor_atoms(c text) RETURNS numeric LANGUAGE sql AS $f$ SELECT 1000::numeric $f$;
CREATE FUNCTION public.ravdic_calculate_service_price(p uuid,q bigint) RETURNS TABLE(currency_code text,denominator bigint,total_numerator numeric) LANGUAGE sql AS $f$ SELECT currency_code,1000000000::bigint,q::numeric*rate FROM public.ravdic_service_prices WHERE price_id=p $f$;
CREATE FUNCTION public.ravdic_create_usage_request(u uuid,s uuid,c text,k text) RETURNS uuid LANGUAGE plpgsql AS $f$
DECLARE r uuid:=gen_random_uuid();BEGIN
 INSERT INTO public.ravdic_usage_requests VALUES(r,u,s,c,k);
 INSERT INTO public.ravdic_usage_request_prices SELECT DISTINCT ON(unit_key) r,unit_key,price_id FROM public.ravdic_service_prices WHERE service_id=s AND currency_code=c AND effective_from<=clock_timestamp() ORDER BY unit_key,effective_from DESC;
 RETURN r;
END $f$;
CREATE FUNCTION public.ravdic_reserve_usage_request(r uuid,a bigint,e timestamptz) RETURNS uuid LANGUAGE plpgsql AS $f$
DECLARE u uuid;h uuid:=gen_random_uuid();w public.ravdic_wallets%ROWTYPE;BEGIN
 SELECT user_id INTO u FROM public.ravdic_usage_requests WHERE request_id=r;
 SELECT * INTO w FROM public.ravdic_wallets WHERE user_id=u FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Wallet unavailable' USING ERRCODE='22023';END IF;
 IF w.balance-w.reserved<a THEN RAISE EXCEPTION 'Insufficient available balance' USING ERRCODE='22023';END IF;
 UPDATE public.ravdic_wallets SET reserved=reserved+a WHERE user_id=u;
 INSERT INTO public.ravdic_wallet_holds VALUES(h,u,a,'active',e);
 INSERT INTO public.ravdic_usage_reservations VALUES(r,h);
 RETURN h;
END $f$;
CREATE FUNCTION public.ravdic_begin_usage_execution(r uuid) RETURNS boolean LANGUAGE plpgsql AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM public.ravdic_usage_executions WHERE request_id=r) THEN RETURN false;END IF;
 INSERT INTO public.ravdic_usage_executions VALUES(r);RETURN true;
END $f$;
CREATE FUNCTION public.ravdic_record_usage_item(r uuid,k text,q bigint) RETURNS uuid LANGUAGE plpgsql AS $f$
BEGIN
 INSERT INTO public.ravdic_usage_items VALUES(r,k,q) ON CONFLICT DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM public.ravdic_usage_items WHERE request_id=r AND unit_key=k AND quantity=q) THEN RAISE EXCEPTION 'fixture quantity conflict';END IF;
 RETURN gen_random_uuid();
END $f$;
CREATE FUNCTION public.ravdic_complete_usage_request(r uuid) RETURNS bigint LANGUAGE plpgsql AS $f$
DECLARE n bigint;h public.ravdic_wallet_holds%ROWTYPE;BEGIN
 SELECT amount_minor INTO n FROM public.ravdic_usage_settlements WHERE request_id=r;
 IF FOUND THEN RETURN n;END IF;
 SELECT w.* INTO h FROM public.ravdic_wallet_holds w JOIN public.ravdic_usage_reservations v ON w.hold_id=v.hold_id WHERE v.request_id=r;
 SELECT floor(sum(i.quantity*p.rate)/1000.0)::bigint INTO n FROM public.ravdic_usage_items i JOIN public.ravdic_usage_request_prices s USING(request_id,unit_key) JOIN public.ravdic_service_prices p USING(price_id) WHERE request_id=r;
 IF n>h.amount THEN RAISE EXCEPTION 'fixture overrun';END IF;
 UPDATE public.ravdic_wallets SET reserved=reserved-h.amount,balance=balance-n WHERE user_id=h.user_id;
 UPDATE public.ravdic_wallet_holds SET status='captured' WHERE hold_id=h.hold_id;
 INSERT INTO public.ravdic_usage_settlements VALUES(r,h.user_id,h.hold_id,n);
 RETURN n;
END $f$;
\ir quick-chat-wallet-bridge-install-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_quick_chat_current_v1(uuid,uuid,text),public.ai_quick_chat_capability_v1(uuid,uuid,text),public.ai_quick_chat_reserve_v1(uuid,uuid,text,uuid,text,text,text,int),public.ai_quick_chat_mark_dispatch_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_quick_chat_unknown_v1(uuid,uuid,uuid,uuid),public.ai_quick_chat_settle_v1(uuid,uuid,uuid,uuid,text,text) TO service_role;
INSERT INTO public.ravdic_billing_services VALUES('aaaaaaaa-0000-4000-8000-000000000001','ai_studio','genapi','grok-4-6',true);
INSERT INTO public.ravdic_service_prices VALUES
 ('aaaaaaaa-0000-4000-8000-000000000011','aaaaaaaa-0000-4000-8000-000000000001','RUB','input',clock_timestamp()-interval '1 minute',100),
 ('aaaaaaaa-0000-4000-8000-000000000012','aaaaaaaa-0000-4000-8000-000000000001','RUB','output',clock_timestamp()-interval '1 minute',100);
INSERT INTO ravdic_quick_chat_private.model_proofs VALUES('grok-4-6','aaaaaaaa-0000-4000-8000-000000000001','grok-4-6',6000,100,100,'input','output','{"input":"aaaaaaaa-0000-4000-8000-000000000011","output":"aaaaaaaa-0000-4000-8000-000000000012"}','{"input":100,"output":100}',repeat('a',64),clock_timestamp()+interval '1 hour',true);
INSERT INTO public.ravdic_wallets VALUES('11111111-1111-4111-8111-111111111111',100,0);
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';q uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11';BEGIN
 IF (public.ai_quick_chat_capability_v1(a,s,'aal2')->>'enabled')::boolean THEN RAISE EXCEPTION 'default enabled';END IF;
 IF public.ai_quick_chat_reserve_v1(a,s,'aal2',q,'grok-4-6','grok-4-6',repeat('c',64),40)->>'state'<>'denied' THEN RAISE EXCEPTION 'default reserve';END IF;
 IF has_table_privilege('service_role','ravdic_quick_chat_private.verified_receipts','INSERT') OR has_function_privilege('authenticated','public.ai_quick_chat_reserve_v1(uuid,uuid,text,uuid,text,text,text,int)','EXECUTE') THEN RAISE EXCEPTION 'unsafe grant';END IF;
END $f$;
UPDATE ravdic_quick_chat_private.control SET enabled=true;
UPDATE public.ravdic_currencies SET is_enabled=true,spending_enabled=true WHERE currency_code='RUB';
UPDATE ravdic_quick_chat_private.model_proofs SET max_tokens=101;
DO $f$ BEGIN IF (public.ai_quick_chat_capability_v1('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','aal2')->>'enabled')::boolean THEN RAISE EXCEPTION 'output cap exceeds funded proof';END IF;END $f$;
UPDATE ravdic_quick_chat_private.model_proofs SET max_tokens=100;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:='22222222-2222-4222-8222-222222222222';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';sb uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2';q uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11';r jsonb;cl uuid;h uuid;u uuid;BEGIN
 IF (public.ai_quick_chat_capability_v1(a,s,'aal2')->>'enabled')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'capability missing';END IF;
 BEGIN PERFORM public.ai_quick_chat_reserve_v1(a,sb,'aal2',q,'grok-4-6','grok-4-6',repeat('c',64),40);RAISE EXCEPTION 'foreign session';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF public.ai_quick_chat_reserve_v1(b,sb,'aal2',q,'grok-4-6','grok-4-6',repeat('c',64),40)->>'state'<>'balance' THEN RAISE EXCEPTION 'missing wallet';END IF;
 IF EXISTS(SELECT 1 FROM public.ravdic_usage_requests WHERE user_id=b) THEN RAISE EXCEPTION 'failed attempt persisted';END IF;
 r:=public.ai_quick_chat_reserve_v1(a,s,'aal2',q,'grok-4-6','grok-4-6',repeat('c',64),40);
 IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'reserve failed %',r;END IF;cl:=(r->>'claimId')::uuid;h:=(r->>'holdId')::uuid;
 SELECT usage_request INTO u FROM ravdic_quick_chat_private.attempts WHERE owner_id=a AND client_request=q;
 IF (SELECT reserved FROM public.ravdic_wallets WHERE user_id=a)<>20 THEN RAISE EXCEPTION 'wrong quote';END IF;
 IF public.ai_quick_chat_reserve_v1(a,s,'aal2',q,'grok-4-6','grok-4-6',repeat('d',64),40)->>'state'<>'request_conflict' OR public.ai_quick_chat_reserve_v1(a,s,'aal2',q,'grok-4-6','grok-4-6',repeat('c',64),40)->>'state'<>'reserved' THEN RAISE EXCEPTION 'replay allowed';END IF;
 IF public.ai_quick_chat_mark_dispatch_v1(a,s,'aal2',q,cl,h)->>'state'<>'dispatching' OR public.ai_quick_chat_mark_dispatch_v1(a,s,'aal2',q,cl,h)->>'state'='dispatching' THEN RAISE EXCEPTION 'double dispatch';END IF;
 IF public.ai_quick_chat_settle_v1(a,q,cl,h,'provider-fixture',repeat('e',64))->>'state'<>'unknown' THEN RAISE EXCEPTION 'unverified receipt settled';END IF;
 PERFORM public.ai_quick_chat_unknown_v1(a,q,cl,h);
 IF (SELECT status FROM public.ravdic_wallet_holds WHERE hold_id=h)<>'active' THEN RAISE EXCEPTION 'unknown released';END IF;
 -- Synthetic trusted reconciliation fixture only; real table deliberately has NO writer.
 INSERT INTO ravdic_quick_chat_private.verified_receipts VALUES(u,'provider-fixture',repeat('e',64),'{"input":30,"output":20}',repeat('f',64),clock_timestamp());
 IF public.ai_quick_chat_settle_v1(b,q,cl,h,'provider-fixture',repeat('e',64))->>'state'<>'denied' THEN RAISE EXCEPTION 'foreign settle';END IF;
 IF public.ai_quick_chat_settle_v1(a,q,cl,h,'provider-fixture',repeat('0',64))->>'state'<>'unknown' THEN RAISE EXCEPTION 'wrong evidence';END IF;
 r:=public.ai_quick_chat_settle_v1(a,q,cl,h,'provider-fixture',repeat('e',64));IF r->>'state'<>'settled' OR r->>'receiptId'<>u::text THEN RAISE EXCEPTION 'settlement missing %',r;END IF;
 PERFORM public.ai_quick_chat_settle_v1(a,q,cl,h,'provider-fixture',repeat('e',64));PERFORM public.ai_quick_chat_unknown_v1(a,q,cl,h);
 IF (SELECT balance FROM public.ravdic_wallets WHERE user_id=a)<>95 OR (SELECT reserved FROM public.ravdic_wallets WHERE user_id=a)<>0 OR (SELECT count(*) FROM public.ravdic_usage_settlements)<>1 OR (SELECT state FROM ravdic_quick_chat_private.attempts WHERE owner_id=a AND client_request=q)<>'settled' THEN RAISE EXCEPTION 'duplicate settlement';END IF;
END $f$;
INSERT INTO public.ravdic_service_prices VALUES('aaaaaaaa-0000-4000-8000-000000000013','aaaaaaaa-0000-4000-8000-000000000001','RUB','input',clock_timestamp()+interval '1 microsecond',200);
SELECT pg_sleep(0.01);
DO $f$ BEGIN IF (public.ai_quick_chat_capability_v1('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','aal2')->>'enabled')::boolean THEN RAISE EXCEPTION 'stale tariff allowed';END IF;END $f$;
-- Stable product model ID may differ from actual provider slug. Billing binds provider
-- route (deepseek-chat) exactly, not a UI alias.
INSERT INTO public.ravdic_billing_services VALUES('aaaaaaaa-0000-4000-8000-000000000002','ai_studio','genapi','deepseek-chat',true);
INSERT INTO public.ravdic_service_prices VALUES
 ('aaaaaaaa-0000-4000-8000-000000000021','aaaaaaaa-0000-4000-8000-000000000002','RUB','input',clock_timestamp()-interval '1 minute',100),
 ('aaaaaaaa-0000-4000-8000-000000000022','aaaaaaaa-0000-4000-8000-000000000002','RUB','output',clock_timestamp()-interval '1 minute',100);
INSERT INTO ravdic_quick_chat_private.model_proofs VALUES('deepseek-v3-2','aaaaaaaa-0000-4000-8000-000000000002','deepseek-chat',6000,100,100,'input','output','{"input":"aaaaaaaa-0000-4000-8000-000000000021","output":"aaaaaaaa-0000-4000-8000-000000000022"}','{"input":100,"output":100}',repeat('b',64),clock_timestamp()+interval '1 hour',true);
DO $f$ DECLARE c jsonb;BEGIN
 c:=public.ai_quick_chat_capability_v1('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','aal2');
 IF NOT (c->'modelIds' ? 'deepseek-v3-2') THEN RAISE EXCEPTION 'exact provider slug not admitted';END IF;
 UPDATE public.ravdic_billing_services SET model_key='deepseek-v3-2' WHERE service_id='aaaaaaaa-0000-4000-8000-000000000002';
 c:=public.ai_quick_chat_capability_v1('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','aal2');
 IF c->'modelIds' ? 'deepseek-v3-2' THEN RAISE EXCEPTION 'UI alias bound instead of provider slug';END IF;
END $f$;
SELECT 'QUICK_CHAT_WALLET_BRIDGE_PASS';
