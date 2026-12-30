WITH scoped AS (
 SELECT oid,nspname,nspowner,nspacl FROM pg_catalog.pg_namespace
 WHERE (nspname IN('public','auth','storage') OR starts_with(nspname,'ravdic_')) AND nspname<>'ravdic_workspace_pilot_private'
), relations AS (
 SELECT c.* FROM pg_catalog.pg_class c JOIN scoped n ON n.oid=c.relnamespace
 WHERE c.relkind IN('r','p','v','m','S','f','i','I')
), functions AS (
 SELECT p.*,n.nspname, p.oid IN(
 'ravdic_shared_route_private.workspace_owner(uuid)'::regprocedure,
 'public.ai_shared_workspace_capability_v2(uuid)'::regprocedure,
 'public.ai_shared_workspace_enroll_v2(uuid,uuid,text,boolean)'::regprocedure,
 'public.ai_shared_workspace_import_v2(uuid,bigint,uuid,uuid,text,text,text,boolean)'::regprocedure) AS patched
 FROM pg_catalog.pg_proc p JOIN scoped n ON n.oid=p.pronamespace
), role_scope AS (
 SELECT oid,rolname,rolsuper,rolinherit,rolcreaterole,rolcreatedb,rolcanlogin,rolreplication,rolbypassrls FROM pg_catalog.pg_roles
 WHERE rolname IN('postgres','anon','authenticated','service_role','ravdic_shared_writer','ravdic_shared_settler','ravdic_shared_deleter')
), ordinary_items(k,v) AS (
 SELECT 'schema:'||oid,jsonb_build_array(nspname,nspowner,nspacl::text) FROM scoped
 UNION ALL SELECT 'relation:'||oid,jsonb_build_array(relname,relnamespace,reltype,relowner,relkind,relpersistence,relrowsecurity,relforcerowsecurity,relacl::text,reloptions,relispartition,relpartbound::text) FROM relations
 UNION ALL SELECT 'column:'||a.attrelid||':'||a.attnum,jsonb_build_array(a.attname,a.atttypid,a.atttypmod,a.attnotnull,a.atthasdef,a.attidentity,a.attgenerated,a.attisdropped,a.attcollation,a.attacl::text,d.adbin::text) FROM pg_catalog.pg_attribute a JOIN relations r ON r.oid=a.attrelid LEFT JOIN pg_catalog.pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum WHERE a.attnum>0
 UNION ALL SELECT 'constraint:'||c.oid,jsonb_build_array(c.conname,c.connamespace,c.contype,c.condeferrable,c.condeferred,c.convalidated,c.conrelid,c.contypid,c.conindid,c.confrelid,c.confupdtype,c.confdeltype,c.confmatchtype,c.conkey,c.confkey,c.conbin::text) FROM pg_catalog.pg_constraint c JOIN scoped n ON n.oid=c.connamespace
 UNION ALL SELECT 'index:'||i.indexrelid,jsonb_build_array(i.indrelid,i.indnatts,i.indnkeyatts,i.indisunique,i.indisprimary,i.indisexclusion,i.indimmediate,i.indisclustered,i.indisvalid,i.indisready,i.indkey::text,i.indclass::text,i.indoption::text,i.indexprs::text,i.indpred::text) FROM pg_catalog.pg_index i JOIN relations r ON r.oid=i.indexrelid
 UNION ALL SELECT 'policy:'||p.oid,jsonb_build_array(p.polname,p.polrelid,p.polcmd,p.polpermissive,p.polroles,p.polqual::text,p.polwithcheck::text) FROM pg_catalog.pg_policy p JOIN relations r ON r.oid=p.polrelid
 UNION ALL SELECT 'trigger:'||t.oid,jsonb_build_array(t.tgrelid,t.tgname,t.tgfoid,t.tgtype,t.tgenabled,t.tgconstraint,t.tgdeferrable,t.tginitdeferred,t.tgnargs,t.tgattr::text,encode(t.tgargs,'hex'),t.tgqual::text) FROM pg_catalog.pg_trigger t JOIN relations r ON r.oid=t.tgrelid WHERE NOT t.tgisinternal
 UNION ALL SELECT 'rewrite:'||w.oid,jsonb_build_array(w.rulename,w.ev_class,w.ev_type,w.ev_enabled,w.is_instead,w.ev_qual::text,w.ev_action::text) FROM pg_catalog.pg_rewrite w JOIN relations r ON r.oid=w.ev_class
 UNION ALL SELECT 'default_acl:'||d.oid,jsonb_build_array(d.defaclrole,d.defaclnamespace,d.defaclobjtype,d.defaclacl::text) FROM pg_catalog.pg_default_acl d WHERE d.defaclnamespace=0 OR EXISTS(SELECT FROM scoped n WHERE n.oid=d.defaclnamespace)
 UNION ALL SELECT 'role:'||oid,to_jsonb(r) FROM role_scope r
 UNION ALL SELECT 'membership:'||m.oid,jsonb_build_array(m.roleid,m.member,m.grantor,m.admin_option,m.inherit_option,m.set_option) FROM pg_catalog.pg_auth_members m WHERE EXISTS(SELECT FROM role_scope r WHERE r.oid IN(m.roleid,m.member))
), proc_items(k,protected,v) AS (
 SELECT 'proc:'||p.oid,
 jsonb_build_array(p.proname,p.pronamespace,p.proowner,p.prolang,p.prokind,p.prosecdef,p.proleakproof,p.proisstrict,p.proretset,p.provolatile,p.proparallel,p.pronargs,p.pronargdefaults,p.prorettype,p.proargtypes::text,p.proallargtypes,p.proargmodes,p.proargnames,p.proargdefaults::text,p.protrftypes,p.proconfig,p.proacl::text,p.procost,p.prorows,p.prosupport::oid,p.probin,CASE WHEN NOT patched THEN md5(p.prosrc||coalesce(p.prosqlbody::text,'')) END),
 jsonb_build_array(md5(p.prosrc||coalesce(p.prosqlbody::text,'')),p.oid)
 FROM functions p
), all_items AS (
 SELECT k,v,v AS protected FROM ordinary_items
 UNION ALL SELECT k,jsonb_build_array(protected,v),protected FROM proc_items
)
SELECT encode(sha256(convert_to(jsonb_agg(jsonb_build_array(k,v) ORDER BY k)::text,'UTF8')),'hex') AS full_fingerprint,
 encode(sha256(convert_to(jsonb_agg(jsonb_build_array(k,protected) ORDER BY k)::text,'UTF8')),'hex') AS protected_fingerprint,
 count(*) AS item_count,(SELECT count(*) FROM relations WHERE relkind IN('r','p')) AS relation_count,
 (SELECT count(*) FROM relations r JOIN scoped n ON n.oid=r.relnamespace WHERE r.relkind IN('r','p') AND n.nspname='ravdic_shared_route_private') AS canonical_tables,
 (SELECT count(*) FROM functions WHERE patched) AS patched_targets
 FROM all_items;
