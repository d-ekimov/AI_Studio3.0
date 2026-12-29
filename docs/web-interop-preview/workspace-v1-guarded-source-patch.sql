-- Reviewed old workspace source fence. No actual source bodies copied.
-- Requires the disabled canonical workspace schema; guarded, rollback-only.
BEGIN;
DO $f$
DECLARE target record;oid_before oid;old_def text;old_body text;new_body text;old_acl aclitem[];old_owner oid;old_config text[];old_vol "char";old_sec boolean;patched integer:=0;
 anchor constant text:=' IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION ''account mismatch'' USING ERRCODE=''42501'';END IF;';
BEGIN
 IF to_regprocedure('ravdic_shared_route_private.workspace_sealed(uuid)') IS NULL OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE singleton AND mode='disabled' AND NOT workspace_ready)
 THEN RAISE EXCEPTION 'Workspace prerequisite must be installed disabled';END IF;
 FOR target IN SELECT * FROM (VALUES
('ai_mobile_workspace_read_v1(uuid, text)','268d0edf99f8ed49d33e03920acec580','s'),
('ai_mobile_workspace_write_v1(uuid, text, bigint, uuid, jsonb)','47547e89c25a23583754323489080f30','v')
 ) AS expected(signature,definition_md5,volatility)
 LOOP
  oid_before:=to_regprocedure('public.'||target.signature);
  IF oid_before IS NULL THEN RAISE EXCEPTION 'Reviewed workspace function missing';END IF;
  SELECT pg_get_functiondef(p.oid),p.prosrc,p.proacl,p.proowner,p.proconfig,p.provolatile,p.prosecdef INTO old_def,old_body,old_acl,old_owner,old_config,old_vol,old_sec FROM pg_proc p WHERE p.oid=oid_before;
  IF md5(old_def) IS DISTINCT FROM target.definition_md5 OR pg_get_userbyid(old_owner)<>'postgres' OR old_vol::text<>target.volatility OR NOT old_sec OR NOT has_function_privilege('authenticated',oid_before,'execute') OR has_function_privilege('anon',oid_before,'execute')
  THEN RAISE EXCEPTION 'Reviewed workspace definition/ACL drift %',target.signature;END IF;
  IF length(old_body)-length(replace(old_body,anchor,''))<>length(anchor) OR position('shared_workspace_v2_required' in old_body)>0 THEN RAISE EXCEPTION 'Workspace source anchor mismatch';END IF;
  new_body:=replace(old_body,anchor,anchor||E'\n IF p_kind IN (''projects'',''tasks'') AND ravdic_shared_route_private.workspace_sealed(p_expected_user) THEN RETURN jsonb_build_object(''status'',''shared_workspace_v2_required'');END IF;');
  IF length(old_def)-length(replace(old_def,old_body,''))<>length(old_body) OR new_body=old_body THEN RAISE EXCEPTION 'Workspace body anchor mismatch';END IF;
  EXECUTE replace(old_def,old_body,new_body);
  IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=oid_before AND p.prosrc=new_body AND p.proowner=old_owner AND p.proacl IS NOT DISTINCT FROM old_acl AND p.proconfig IS NOT DISTINCT FROM old_config AND p.provolatile=old_vol AND p.prosecdef=old_sec)
  THEN RAISE EXCEPTION 'Workspace function identity drift';END IF;
  patched:=patched+1;
 END LOOP;
 IF patched<>2 THEN RAISE EXCEPTION 'Incomplete workspace guard set';END IF;
END $f$;
ROLLBACK;
