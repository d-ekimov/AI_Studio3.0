-- Workspace-only closed pilot gate review, not a deployment migration.
-- No activation, allowlist entry, enrolment or data import. Rollback-only.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='60s';
DO $guard$
DECLARE x record;actual text;
BEGIN
 IF to_regnamespace('ravdic_workspace_pilot_private') IS NOT NULL OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE singleton AND mode='disabled' AND NOT metadata_ready AND NOT turn_ready AND NOT delete_ready AND NOT upload_ready AND NOT workspace_ready)
 OR EXISTS(SELECT FROM ravdic_shared_route_private.pilot_accounts) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_receipts) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_import_batches)
 THEN RAISE EXCEPTION 'WORKSPACE_ONLY_GATE_SOURCE_NOT_FRESH';END IF;
 FOR x IN SELECT * FROM (VALUES
 ('public.ai_mobile_chat_cloud_authorized_v1(uuid)','e66c52825fe7ba7837ce1bed28e9b9f8'),
 ('public.ravdic_user_has_product_access(uuid,text)','937766a624d23d70f710ca8b7bcd9842'),
 ('auth.uid()','ea3b41bf29e2ad573067939329aa088e'),
 ('auth.jwt()','20054548ba2003f61a6bcb472175700b'),
 ('ravdic_legacy_envelope_private.assert_owner(uuid)','056f3dbac2df156c0cd59f10bd23313e'),
 ('ravdic_shared_route_private.assert_prepare_owner(uuid)','19c4ad9aebeaca18424a7b6e7258bab8'),
 ('ravdic_shared_route_private.assert_metadata_owner(uuid)','ec5e3081d341ad69d0a782017e81407d'),
 ('ravdic_shared_route_private.assert_service_claim_owner(uuid,uuid,text)','bd831a03832a56581b66f06d559a761d'),
 ('ravdic_shared_route_private.is_sealed(uuid)','b15a9a67747bda68a2da5fc51adfa38d'),
 ('ravdic_shared_route_private.workspace_legacy_fence()','e5df246da7921370cc0f20ff947eea0a'),
 ('ravdic_shared_route_private.workspace_sealed(uuid)','ce771da4158a79742b4b1de599566e92'),
 ('ravdic_shared_route_private.workspace_owner(uuid)','2b17adae9e47068bd53b05b4dfc38992'),
 ('public.ai_shared_workspace_capability_v2(uuid)','83a4b709705a1120799e9054426db832'),
 ('public.ai_shared_workspace_enroll_v2(uuid,uuid,text,boolean)','05cb247fe379b0d7c07b0872ce7330ff'),
 ('public.ai_shared_workspace_import_v2(uuid,bigint,uuid,uuid,text,text,text,boolean)','12f452b6020f90fb94b0ad16046a2a3f'),
 ('public.ai_shared_workspace_read_v2(uuid)','37a20f32915eab49b30ed4684fedd32f'),
 ('public.ai_shared_workspace_apply_v2(uuid,bigint,uuid,jsonb)','b7630966e890e0c8576804639292879f'),
 ('public.ai_shared_workspace_receipt_v2(uuid,uuid)','1103a91a62fc08590551ec4e5477fcf6'),
 ('public.ai_mobile_workspace_read_v1(uuid,text)','900a520179c30981e9166e2a3064a54f'),
 ('public.ai_mobile_workspace_write_v1(uuid,text,bigint,uuid,jsonb)','7927d3d3721c01244206b857ae3eb1af')
 ) AS e(signature,digest)
 LOOP
  IF to_regprocedure(x.signature) IS NULL THEN RAISE EXCEPTION 'WORKSPACE_ONLY_DEPENDENCY_MISSING %',x.signature;END IF;
  SELECT md5(pg_get_functiondef(to_regprocedure(x.signature))) INTO actual;
  IF actual IS DISTINCT FROM x.digest THEN RAISE EXCEPTION 'WORKSPACE_ONLY_DEPENDENCY_DRIFT %',x.signature;END IF;
 END LOOP;
 IF has_function_privilege('authenticated','public.ai_shared_workspace_enroll_v2(uuid,uuid,text,boolean)','EXECUTE') OR NOT has_function_privilege('service_role','public.ai_shared_workspace_enroll_v2(uuid,uuid,text,boolean)','EXECUTE') OR has_function_privilege('anon','public.ai_shared_workspace_capability_v2(uuid)','EXECUTE') THEN RAISE EXCEPTION 'WORKSPACE_ONLY_SOURCE_ACL_DRIFT';END IF;
END $guard$;
CREATE SCHEMA ravdic_workspace_pilot_private;
REVOKE ALL ON SCHEMA ravdic_workspace_pilot_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ravdic_workspace_pilot_private.control(singleton boolean PRIMARY KEY CHECK(singleton),mode text NOT NULL CHECK(mode IN('disabled','pilot')));
INSERT INTO ravdic_workspace_pilot_private.control VALUES(true,'disabled');
CREATE TABLE ravdic_workspace_pilot_private.pilot_accounts(
 user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
 authorized_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 expires_at timestamptz NOT NULL CHECK(expires_at>authorized_at AND expires_at<=authorized_at+interval '2 hours'),
 enrollment_allowed boolean NOT NULL DEFAULT false
);
ALTER TABLE ravdic_workspace_pilot_private.control ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_workspace_pilot_private.pilot_accounts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_workspace_pilot_private FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_workspace_pilot_private.pilot_applies(p_user uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE m text;BEGIN
 SELECT mode INTO STRICT m FROM ravdic_workspace_pilot_private.control WHERE singleton FOR SHARE;
 RETURN m='pilot' AND p_user IS NOT NULL AND EXISTS(SELECT 1 FROM ravdic_workspace_pilot_private.pilot_accounts WHERE user_id=p_user AND expires_at>statement_timestamp());
END $f$;
CREATE FUNCTION ravdic_workspace_pilot_private.assert_isolated() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE singleton AND mode='disabled' AND NOT metadata_ready AND NOT turn_ready AND NOT delete_ready AND NOT upload_ready AND NOT workspace_ready FOR SHARE)
 OR EXISTS(SELECT FROM ravdic_shared_route_private.pilot_accounts) THEN RAISE EXCEPTION 'Workspace pilot unavailable' USING ERRCODE='42501';END IF;
END $f$;
CREATE FUNCTION ravdic_workspace_pilot_private.assert_service_owner(p_owner uuid,p_session uuid,p_aal text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE sess auth.sessions%ROWTYPE;
BEGIN
 PERFORM ravdic_workspace_pilot_private.assert_isolated();
 IF NOT ravdic_workspace_pilot_private.pilot_applies(p_owner) OR p_session IS NULL OR p_aal IS NULL OR p_aal NOT IN('aal1','aal2') OR NOT coalesce(public.ravdic_user_has_product_access(p_owner,'ai_studio'),false)
 THEN RAISE EXCEPTION 'Workspace pilot unavailable' USING ERRCODE='42501';END IF;
 SELECT * INTO sess FROM auth.sessions WHERE id=p_session AND user_id=p_owner AND oauth_client_id IS NULL AND (not_after IS NULL OR not_after>statement_timestamp());
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=p_owner AND u.deleted_at IS NULL AND NOT u.is_anonymous AND (u.banned_until IS NULL OR u.banned_until<=statement_timestamp()) AND (u.email_confirmed_at IS NOT NULL OR u.phone_confirmed_at IS NOT NULL))
 OR (p_aal='aal2' AND sess.aal::text IS DISTINCT FROM 'aal2')
 OR (EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=p_owner AND f.status::text='verified') AND (p_aal IS DISTINCT FROM 'aal2' OR sess.aal::text IS DISTINCT FROM 'aal2'))
 THEN RAISE EXCEPTION 'Workspace pilot unavailable' USING ERRCODE='42501';END IF;
END $f$;
CREATE FUNCTION ravdic_workspace_pilot_private.assert_current_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid:=auth.uid();claims jsonb:=auth.jwt();sid text;
BEGIN
 sid:=claims->>'session_id';
 IF u IS NULL OR u IS DISTINCT FROM p_expected OR claims->>'role' IS DISTINCT FROM 'authenticated' OR claims->>'client_id' IS NOT NULL OR sid IS NULL OR sid!~'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(u),false)
 THEN RAISE EXCEPTION 'Workspace pilot unavailable' USING ERRCODE='42501';END IF;
 PERFORM ravdic_workspace_pilot_private.assert_service_owner(u,sid::uuid,claims->>'aal');RETURN u;
END $f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_workspace_pilot_private FROM PUBLIC,anon,authenticated,service_role;
-- Exact body-only changes preserve old shared route branch, owner, ACL and identity.
DO $patch$
DECLARE x record;p record;old_def text;new_body text;old_acl aclitem[];old_owner oid;old_config text[];old_vol "char";old_sec boolean;patched int:=0;
BEGIN
 FOR x IN SELECT * FROM (VALUES
 ('ravdic_shared_route_private.workspace_owner(uuid)',
  ' u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);',
  E' IF ravdic_workspace_pilot_private.pilot_applies(p_expected) THEN\n  u:=ravdic_workspace_pilot_private.assert_current_owner(p_expected);\n  IF NOT ravdic_shared_route_private.workspace_sealed(u) THEN RAISE EXCEPTION ''shared workspace unavailable'' USING ERRCODE=''42501'';END IF;\n  RETURN u;\n END IF;\n u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);'),
 ('public.ai_shared_workspace_capability_v2(uuid)',
  ' u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);',
  E' IF ravdic_workspace_pilot_private.pilot_applies(p_expected) THEN\n  u:=ravdic_workspace_pilot_private.assert_current_owner(p_expected);\n  RETURN jsonb_build_object(''version'',2,''enabled'',ravdic_shared_route_private.workspace_sealed(u),''sealed'',ravdic_shared_route_private.workspace_sealed(u));\n END IF;\n u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);'),
 ('public.ai_shared_workspace_enroll_v2(uuid,uuid,text,boolean)',
  E' PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);\n SELECT workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;',
  E' IF ravdic_workspace_pilot_private.pilot_applies(p_owner) THEN\n  PERFORM ravdic_workspace_pilot_private.assert_service_owner(p_owner,p_session,p_aal);\n  SELECT enrollment_allowed INTO STRICT ready FROM ravdic_workspace_pilot_private.pilot_accounts WHERE user_id=p_owner AND expires_at>statement_timestamp();\n ELSE\n  PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);\n  SELECT workspace_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;\n END IF;'),
 ('public.ai_shared_workspace_import_v2(uuid,bigint,uuid,uuid,text,text,text,boolean)',
  ' u:=ravdic_shared_route_private.workspace_owner(p_expected);',
  E' u:=ravdic_shared_route_private.workspace_owner(p_expected);\n IF ravdic_workspace_pilot_private.pilot_applies(u) THEN RAISE EXCEPTION ''Workspace pilot does not allow imports'' USING ERRCODE=''42501'';END IF;')
 ) AS changes(signature,anchor,replacement)
 LOOP
  SELECT p0.oid,p0.prosrc,p0.proacl,p0.proowner,p0.proconfig,p0.provolatile,p0.prosecdef INTO STRICT p FROM pg_proc p0 WHERE p0.oid=to_regprocedure(x.signature);
  old_def:=pg_get_functiondef(p.oid);old_acl:=p.proacl;old_owner:=p.proowner;old_config:=p.proconfig;old_vol:=p.provolatile;old_sec:=p.prosecdef;
  IF pg_get_userbyid(old_owner)<>'postgres' OR NOT old_sec OR length(p.prosrc)-length(replace(p.prosrc,x.anchor,''))<>length(x.anchor) OR length(old_def)-length(replace(old_def,p.prosrc,''))<>length(p.prosrc) THEN RAISE EXCEPTION 'WORKSPACE_ONLY_PATCH_ANCHOR_DRIFT %',x.signature;END IF;
  new_body:=replace(p.prosrc,x.anchor,x.replacement);
  EXECUTE replace(old_def,p.prosrc,new_body);
  IF NOT EXISTS(SELECT 1 FROM pg_proc z WHERE z.oid=p.oid AND z.prosrc=new_body AND z.proowner=old_owner AND z.proacl IS NOT DISTINCT FROM old_acl AND z.proconfig IS NOT DISTINCT FROM old_config AND z.provolatile=old_vol AND z.prosecdef=old_sec) THEN RAISE EXCEPTION 'WORKSPACE_ONLY_PATCH_IDENTITY_DRIFT %',x.signature;END IF;
  patched:=patched+1;
 END LOOP;
 IF patched<>4 THEN RAISE EXCEPTION 'WORKSPACE_ONLY_PATCH_INCOMPLETE';END IF;
END $patch$;
DO $final$
BEGIN
 IF NOT EXISTS(SELECT FROM ravdic_workspace_pilot_private.control WHERE singleton AND mode='disabled') OR EXISTS(SELECT FROM ravdic_workspace_pilot_private.pilot_accounts) OR EXISTS(SELECT FROM ravdic_shared_route_private.workspace_heads) THEN RAISE EXCEPTION 'WORKSPACE_ONLY_DEFAULT_GATE_NOT_CLOSED';END IF;
 PERFORM ravdic_workspace_pilot_private.assert_isolated();
END $final$;
ROLLBACK;
