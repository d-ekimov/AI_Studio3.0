WITH ns AS (
 SELECT oid,nspname,nspowner,nspacl FROM pg_namespace WHERE nspname IN('public','storage') OR nspname LIKE 'ravdic_%'
), rel AS (
 SELECT c.oid,n.nspname,c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity,pg_get_userbyid(c.relowner) AS owner,c.relacl::text acl,c.reloptions::text options
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE c.relkind IN('r','p','v','m','S') AND (n.oid IN(SELECT oid FROM ns) OR(n.nspname='auth' AND c.relname IN('users','sessions','mfa_factors')))
), col AS (
 SELECT r.nspname,r.relname,a.attnum,a.attname,format_type(a.atttypid,a.atttypmod) typ,a.attnotnull,a.attidentity,a.attgenerated,pg_get_expr(d.adbin,d.adrelid) def,a.attacl::text acl
 FROM rel r JOIN pg_attribute a ON a.attrelid=r.oid LEFT JOIN pg_attrdef d ON d.adrelid=r.oid AND d.adnum=a.attnum WHERE a.attnum>0 AND NOT a.attisdropped
), con AS (
 SELECT r.nspname,r.relname,c.conname,c.contype,c.convalidated,pg_get_constraintdef(c.oid,true) def FROM pg_constraint c JOIN rel r ON r.oid=c.conrelid
), pol AS (
 SELECT r.nspname,r.relname,p.polname,p.polcmd,p.polpermissive,ARRAY(SELECT x::text FROM unnest(p.polroles) x ORDER BY x) roles,pg_get_expr(p.polqual,p.polrelid) qual,pg_get_expr(p.polwithcheck,p.polrelid) check_expr FROM pg_policy p JOIN rel r ON r.oid=p.polrelid
), fun AS (
 SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args,pg_get_userbyid(p.proowner) owner,p.proacl::text acl,p.prosecdef,p.proconfig,md5(pg_get_functiondef(p.oid)) def
 FROM pg_proc p JOIN ns n ON n.oid=p.pronamespace WHERE p.prokind IN('f','p')
), idx AS (
 SELECT r.nspname,r.relname,c.relname indexname,pg_get_indexdef(i.indexrelid) def,i.indisvalid,i.indisready FROM pg_index i JOIN rel r ON r.oid=i.indrelid JOIN pg_class c ON c.oid=i.indexrelid
), trg AS (
 SELECT r.nspname,r.relname,t.tgname,t.tgenabled,pg_get_triggerdef(t.oid,true) def FROM pg_trigger t JOIN rel r ON r.oid=t.tgrelid WHERE NOT t.tgisinternal
)
SELECT current_setting('server_version') version,
 (SELECT count(*) FROM ns) namespaces,(SELECT md5(coalesce(jsonb_agg(jsonb_build_array(nspname,pg_get_userbyid(nspowner),nspacl::text) ORDER BY nspname)::text,'[]')) FROM ns) namespace_md5,
 (SELECT count(*) FROM rel) relations,(SELECT md5(coalesce(jsonb_agg(to_jsonb(r)-'oid' ORDER BY nspname,relname)::text,'[]')) FROM rel r) relation_md5,
 (SELECT count(*) FROM col) columns,(SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY nspname,relname,attnum)::text,'[]')) FROM col c) column_md5,
 (SELECT count(*) FROM con) constraints,(SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY nspname,relname,conname)::text,'[]')) FROM con c) constraint_md5,
 (SELECT count(*) FROM pol) policies,(SELECT md5(coalesce(jsonb_agg(to_jsonb(p) ORDER BY nspname,relname,polname)::text,'[]')) FROM pol p) policy_md5,
 (SELECT count(*) FROM fun) functions,(SELECT md5(coalesce(jsonb_agg(to_jsonb(f) ORDER BY nspname,proname,args)::text,'[]')) FROM fun f) function_md5,
 (SELECT count(*) FROM idx) indexes,(SELECT md5(coalesce(jsonb_agg(to_jsonb(i) ORDER BY nspname,relname,indexname)::text,'[]')) FROM idx i) index_md5,
 (SELECT count(*) FROM trg) triggers,(SELECT md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY nspname,relname,tgname)::text,'[]')) FROM trg t) trigger_md5;
