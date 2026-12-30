-- Read-only catalogue review only. Never executes DDL or reads user rows.
WITH targets(schema_name,table_name) AS (VALUES ('auth','users'),('auth','sessions'),('auth','mfa_factors'),('public','ai_chats'),('public','ai_messages'),('public','ai_mobile_chat_records'),('public','research_jobs'),('public','research_calls'),('public','research_sources'),('public','multi_ai_messages'),('public','ai_projects'),('public','ai_tasks'),('public','ai_mobile_workspace_records'),('storage','buckets'),('storage','objects'),('ravdic_legacy_envelope_private','control'),('ravdic_legacy_envelope_private','pilot_accounts')),
rels AS (SELECT n.nspname::text ns,c.relname::text nm,c.* FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN targets t ON n.nspname=t.schema_name AND c.relname=t.table_name),
funcs AS (SELECT n.nspname::text ns,p.proname::text nm,p.* FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE (n.nspname='auth' AND p.proname='uid') OR (n.nspname='ravdic_legacy_envelope_private' AND p.proname='assert_owner') OR (n.nspname='public' AND p.proname IN('ai_legacy_chat_envelope_v2','ai_mobile_workspace_read_v1','ai_mobile_workspace_write_v1','ai_mobile_workspace_payload_valid_v1','ai_mobile_chat_cloud_authorized_v1'))),
items AS (
 SELECT 'rel' kind,ns||'.'||nm key,jsonb_build_array(relkind,relrowsecurity,relforcerowsecurity,pg_get_userbyid(relowner),relacl::text) val FROM rels
 UNION ALL SELECT 'col',r.ns||'.'||r.nm||'.'||a.attnum,jsonb_build_array(a.attname,format_type(a.atttypid,a.atttypmod),a.attnotnull,a.attidentity,a.attgenerated,pg_get_expr(d.adbin,d.adrelid),a.attacl::text) FROM rels r JOIN pg_attribute a ON a.attrelid=r.oid AND a.attnum>0 AND NOT a.attisdropped LEFT JOIN pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum
 UNION ALL SELECT 'constraint',r.ns||'.'||r.nm||'.'||c.conname,jsonb_build_array(c.contype,c.convalidated,pg_get_constraintdef(c.oid)) FROM rels r JOIN pg_constraint c ON c.conrelid=r.oid
 UNION ALL SELECT 'index',r.ns||'.'||r.nm||'.'||x.relname,jsonb_build_array(i.indisvalid,i.indisready,pg_get_indexdef(i.indexrelid)) FROM rels r JOIN pg_index i ON i.indrelid=r.oid JOIN pg_class x ON x.oid=i.indexrelid
 UNION ALL SELECT 'trigger',r.ns||'.'||r.nm||'.'||t.tgname,jsonb_build_array(t.tgenabled,pg_get_triggerdef(t.oid)) FROM rels r JOIN pg_trigger t ON t.tgrelid=r.oid AND NOT t.tgisinternal
 UNION ALL SELECT 'policy',r.ns||'.'||r.nm||'.'||p.polname,jsonb_build_array(p.polcmd,p.polpermissive,(SELECT array_agg(CASE WHEN o=0 THEN 'PUBLIC' ELSE pg_get_userbyid(o)::text END ORDER BY CASE WHEN o=0 THEN 'PUBLIC' ELSE pg_get_userbyid(o)::text END) FROM unnest(p.polroles) o),pg_get_expr(p.polqual,p.polrelid),pg_get_expr(p.polwithcheck,p.polrelid)) FROM rels r JOIN pg_policy p ON p.polrelid=r.oid
 UNION ALL SELECT 'function',ns||'.'||nm||'('||pg_get_function_identity_arguments(oid)||')',jsonb_build_array(md5(pg_get_functiondef(oid)),pg_get_userbyid(proowner),proacl::text,proconfig,provolatile,prosecdef) FROM funcs
 UNION ALL SELECT 'schema',nspname,jsonb_build_array(pg_get_userbyid(nspowner),nspacl::text) FROM pg_namespace WHERE nspname IN('public','auth','storage','ravdic_legacy_envelope_private')
 UNION ALL SELECT 'role',rolname,jsonb_build_array(rolcanlogin,rolsuper,rolinherit,rolbypassrls,rolcreaterole) FROM pg_roles WHERE rolname IN('postgres','anon','authenticated','service_role')
 )
, fingerprint AS (
 SELECT encode(sha256(convert_to(jsonb_agg(jsonb_build_array(kind,key,val) ORDER BY kind,key)::text,'UTF8')),'hex') fingerprint,count(*) item_count,(SELECT count(*) FROM rels) relation_count,(SELECT count(*) FROM funcs) function_count FROM items
 ), capability AS (
 SELECT current_user::text executor, (SELECT rolcreaterole FROM pg_roles WHERE rolname=current_user) create_role,
 has_schema_privilege(current_user,'public','CREATE WITH GRANT OPTION') public_create_grant,
 has_schema_privilege(current_user,'public','USAGE WITH GRANT OPTION') public_usage_grant,
 has_schema_privilege(current_user,'auth','USAGE') auth_usage,
 has_schema_privilege(current_user,'auth','USAGE WITH GRANT OPTION') auth_usage_grant,
 has_function_privilege(current_user,'auth.uid()','EXECUTE') uid_execute,
 has_function_privilege(current_user,'auth.uid()','EXECUTE WITH GRANT OPTION') uid_execute_grant,
 has_table_privilege(current_user,'auth.users','REFERENCES') auth_references,
 has_table_privilege(current_user,'auth.users','SELECT') auth_users_read,
 has_table_privilege(current_user,'auth.sessions','SELECT') auth_sessions_read,
 has_table_privilege(current_user,'auth.mfa_factors','SELECT') auth_factors_read,
 has_schema_privilege(current_user,'ravdic_legacy_envelope_private','USAGE WITH GRANT OPTION') legacy_schema_grant,
 has_function_privilege(current_user,'ravdic_legacy_envelope_private.assert_owner(uuid)','EXECUTE WITH GRANT OPTION') legacy_assert_grant,
 pg_has_role(current_user,(SELECT relowner FROM pg_class WHERE oid='storage.objects'::regclass),'USAGE') storage_owner_usage,
 position('storage.objects' in coalesce(current_setting('supautils.policy_grants',true),''))>0 storage_policy_hook_evidence,
 to_regnamespace('ravdic_shared_route_private') IS NULL AND to_regrole('ravdic_shared_writer') IS NULL AND to_regrole('ravdic_shared_settler') IS NULL AND to_regrole('ravdic_shared_deleter') IS NULL
 AND NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND (p.proname LIKE 'ai_shared_%' OR p.proname LIKE 'ai_mobile_workspace_identity_%')) fresh_target
 )
 SELECT f.*,c.*,
 CASE WHEN NOT c.fresh_target THEN 'STOP_TARGET_ALREADY_CHANGED'
 WHEN f.fingerprint<>'caaabd933efcf194901974b19e05fa007dd630ddd059a54502e356d75c0671bc' OR f.item_count<>402 OR f.relation_count<>17 OR f.function_count<>7 THEN 'STOP_DEPENDENCY_DRIFT'
 WHEN NOT(c.executor='postgres' AND c.create_role AND c.public_create_grant AND c.public_usage_grant AND c.auth_usage AND c.uid_execute AND c.auth_references AND c.auth_users_read AND c.auth_sessions_read AND c.auth_factors_read AND c.legacy_schema_grant AND c.legacy_assert_grant) THEN 'STOP_EXECUTOR_CAPABILITY'
 WHEN NOT(c.storage_owner_usage OR c.storage_policy_hook_evidence) THEN 'STOP_STORAGE_POLICY_CAPABILITY'
 WHEN NOT(c.auth_usage_grant AND c.uid_execute_grant) THEN 'STOP_MANAGED_AUTH_GRANTS_REVIEW_REQUIRED'
 ELSE 'METADATA_GATE_PASS_NOT_INSTALL_APPROVAL' END AS state
 FROM fingerprint f CROSS JOIN capability c;
