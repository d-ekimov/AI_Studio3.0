WITH rels AS (
 SELECT c.oid,n.nspname,c.relname,c.relrowsecurity,c.relforcerowsecurity
 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
 WHERE (n.nspname='public' AND c.relname='ai_mobile_workspace_records') OR (n.nspname='auth' AND c.relname IN('users','sessions','mfa_factors'))
), cols AS (
 SELECT r.nspname,r.relname,a.attnum,a.attname,pg_catalog.format_type(a.atttypid,a.atttypmod) AS data_type,a.attnotnull
 FROM rels r JOIN pg_catalog.pg_attribute a ON a.attrelid=r.oid WHERE a.attnum>0 AND NOT a.attisdropped
), policies AS (
 SELECT r.nspname,r.relname,p.polname,p.polpermissive,p.polcmd,array(SELECT CASE WHEN q=0 THEN 'public' ELSE pg_catalog.pg_get_userbyid(q)::text END FROM unnest(p.polroles) q ORDER BY 1) AS roles,pg_catalog.pg_get_expr(p.polqual,p.polrelid) AS using_expr,pg_catalog.pg_get_expr(p.polwithcheck,p.polrelid) AS check_expr FROM rels r JOIN pg_catalog.pg_policy p ON p.polrelid=r.oid
), grants AS (
 SELECT nspname,relname,relrowsecurity,relforcerowsecurity,has_table_privilege('authenticated',oid,'SELECT,INSERT,UPDATE,DELETE') AS auth_direct,has_table_privilege('anon',oid,'SELECT,INSERT,UPDATE,DELETE') AS anon_direct FROM rels
), constraints AS (
 SELECT r.nspname,r.relname,c.conname,c.contype,pg_catalog.pg_get_constraintdef(c.oid) AS def FROM rels r JOIN pg_catalog.pg_constraint c ON c.conrelid=r.oid
), fn AS (
 SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args,pg_get_functiondef(p.oid) def,has_function_privilege('authenticated',p.oid,'EXECUTE') auth_execute,has_function_privilege('anon',p.oid,'EXECUTE') anon_execute FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
 WHERE (n.nspname='auth' AND p.proname IN('uid','jwt')) OR (n.nspname='public' AND p.proname IN('ai_mobile_chat_cloud_authorized_v1','ai_mobile_workspace_read_v1','ai_mobile_workspace_write_v1','ai_mobile_workspace_payload_valid_v1')) OR (n.nspname='ravdic_mobile_session_gate_private' AND p.proname IN('applies','current_account'))
), snapshot AS (
 SELECT jsonb_build_object('columns',(SELECT jsonb_agg(to_jsonb(cols) ORDER BY nspname,relname,attnum) FROM cols),'policies',(SELECT jsonb_agg(to_jsonb(policies) ORDER BY nspname,relname,polname) FROM policies),'grants',(SELECT jsonb_agg(to_jsonb(grants) ORDER BY nspname,relname) FROM grants),'constraints',(SELECT jsonb_agg(to_jsonb(constraints) ORDER BY nspname,relname,conname) FROM constraints),'functions',(SELECT jsonb_agg(to_jsonb(fn) ORDER BY nspname,proname,args) FROM fn)) AS data
)
SELECT encode(sha256(convert_to(data::text,'UTF8')),'hex') AS fingerprint,(SELECT count(*) FROM rels) AS relations,(SELECT count(*) FROM cols) AS columns,(SELECT count(*) FROM fn) AS functions FROM snapshot;
