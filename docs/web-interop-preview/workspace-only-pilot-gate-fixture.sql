\set ON_ERROR_STOP on
DO $guard$ BEGIN IF current_database()<>'ravdic_phase_c_fixture' OR current_user<>'fixture_root' THEN RAISE EXCEPTION 'fixture only';END IF;END $guard$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $f$
 SELECT jsonb_build_object('sub',nullif(current_setting('fixture.requester',true),''),'role',coalesce(nullif(current_setting('fixture.role',true),''),'authenticated'),'session_id',nullif(current_setting('fixture.session',true),''),'aal',nullif(current_setting('fixture.aal',true),''),'client_id',nullif(current_setting('fixture.clientid',true),''))
$f$;
ALTER FUNCTION auth.jwt() OWNER TO fixture_managed_auth;
GRANT EXECUTE ON FUNCTION auth.jwt() TO PUBLIC;
CREATE TABLE public.ravdic_user_roles(user_id uuid,role_key text);
CREATE TABLE public.ravdic_role_permissions(role_key text,permission_key text);
CREATE TABLE public.ravdic_user_products(user_id uuid,product_key text,access_status text,expires_at timestamptz);
CREATE TABLE public.ravdic_products(product_key text,status text);
ALTER TABLE public.ravdic_user_roles OWNER TO postgres;
ALTER TABLE public.ravdic_role_permissions OWNER TO postgres;
ALTER TABLE public.ravdic_user_products OWNER TO postgres;
ALTER TABLE public.ravdic_products OWNER TO postgres;
CREATE OR REPLACE FUNCTION public.ravdic_user_has_product_access(p_user_id uuid, p_product_key text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
SELECT p_user_id IS NOT NULL
AND EXISTS(SELECT 1 FROM public.ravdic_user_roles ur JOIN public.ravdic_role_permissions rp ON rp.role_key=ur.role_key WHERE ur.user_id=p_user_id AND rp.permission_key='products.use')
AND EXISTS(SELECT 1 FROM public.ravdic_user_products up JOIN public.ravdic_products p ON p.product_key=up.product_key WHERE up.user_id=p_user_id AND up.product_key=p_product_key AND up.access_status IN('active','early_access') AND (up.expires_at IS NULL OR up.expires_at>statement_timestamp()) AND p.status<>'archived');
$function$;

ALTER FUNCTION public.ravdic_user_has_product_access(uuid,text) OWNER TO postgres;
INSERT INTO public.ravdic_products VALUES('ai_studio','released');
INSERT INTO public.ravdic_role_permissions VALUES('ordinary','products.use');
INSERT INTO public.ravdic_user_roles VALUES('11111111-1111-4111-8111-111111111111','ordinary'),('22222222-2222-4222-8222-222222222222','ordinary'),('33333333-3333-4333-8333-333333333333','ordinary');
INSERT INTO public.ravdic_user_products VALUES('11111111-1111-4111-8111-111111111111','ai_studio','early_access',NULL),('33333333-3333-4333-8333-333333333333','ai_studio','early_access',NULL);
UPDATE auth.users SET email_confirmed_at=now() WHERE id='33333333-3333-4333-8333-333333333333';
INSERT INTO auth.sessions VALUES
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb81','22222222-2222-4222-8222-222222222222',NULL,now()+interval '1 hour','aal1'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb82','22222222-2222-4222-8222-222222222222',NULL,now()+interval '1 hour','aal1'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb83','22222222-2222-4222-8222-222222222222',NULL,now()-interval '1 hour','aal1'),
 ('cccccccc-cccc-4ccc-8ccc-cccccccccc81','33333333-3333-4333-8333-333333333333',NULL,now()+interval '1 hour','aal1');
