import {readFileSync} from "node:fs";
import {createHash} from "node:crypto";
const read=name=>readFileSync(new URL(name,import.meta.url),"utf8");
const review=read("workspace-only-pilot-gate-review.sql");
const metadata=read("workspace-only-install-metadata.sql").trim().replace(/;$/,"");
const blob=createHash("sha1").update("blob "+Buffer.byteLength(review)+"\0").update(review).digest("hex");
if(blob!=="f09208f3b69c4445b7d0b08c349f662b082ad104")throw Error("221 source drift");
if(!review.endsWith("ROLLBACK;\n")||review.match(/^BEGIN;/gm)?.length!==1||review.match(/^ROLLBACK;/gm)?.length!==1||review.match(/^COMMIT;/gm))throw Error("review must remain rollback-only");
if((review.match(/^INSERT INTO /gm)||[]).length!==1||!review.includes("INSERT INTO ravdic_workspace_pilot_private.control VALUES(true,'disabled');")||/^\s*(?:UPDATE|DELETE FROM|TRUNCATE|ALTER ROLE|CREATE ROLE|GRANT)\b/im.test(review))throw Error("review write scope drift");
const before=`DO $install_before$
DECLARE f record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'WORKSPACE_ONLY_INSTALL_WRONG_ROLE';END IF;
 SELECT * INTO STRICT f FROM (
${metadata}
 ) m;
 IF f.full_fingerprint<>'ffe84f73db5c1eaf21e004c14475fa3dd3528c32fe07360ac5cc96cfe9d76d96'
 OR f.protected_fingerprint<>'68245e79e18ddda820a31a5c775f4e8805cf7dd04befdc388b8181ce0fa55823'
 OR f.item_count<>4656 OR f.relation_count<>173 OR f.canonical_tables<>17 OR f.patched_targets<>4
 THEN RAISE EXCEPTION 'WORKSPACE_ONLY_INSTALL_METADATA_DRIFT';END IF;
END $install_before$;
LOCK TABLE ravdic_shared_route_private.control, ravdic_shared_route_private.delete_objects, ravdic_shared_route_private.delete_tickets, ravdic_shared_route_private.heads, ravdic_shared_route_private.legacy_dispatches, ravdic_shared_route_private.metadata_receipts, ravdic_shared_route_private.pilot_accounts, ravdic_shared_route_private.retired_requests, ravdic_shared_route_private.retired_research_calls, ravdic_shared_route_private.turns, ravdic_shared_route_private.upload_batches, ravdic_shared_route_private.upload_items, ravdic_shared_route_private.workspace_heads, ravdic_shared_route_private.workspace_import_batches, ravdic_shared_route_private.workspace_import_map, ravdic_shared_route_private.workspace_receipts, ravdic_shared_route_private.workspace_tombstones IN SHARE MODE;
DO $canonical_closed_before$
DECLARE name text; n bigint;
BEGIN
 FOREACH name IN ARRAY ARRAY['control','delete_objects','delete_tickets','heads','legacy_dispatches','metadata_receipts','pilot_accounts','retired_requests','retired_research_calls','turns','upload_batches','upload_items','workspace_heads','workspace_import_batches','workspace_import_map','workspace_receipts','workspace_tombstones'] LOOP
  EXECUTE format('SELECT count(*) FROM ravdic_shared_route_private.%I',name) INTO n;
  IF n<>(CASE WHEN name='control' THEN 1 ELSE 0 END) THEN RAISE EXCEPTION 'WORKSPACE_ONLY_INSTALL_CANONICAL_DATA_DRIFT';END IF;
 END LOOP;
END $canonical_closed_before$;
`;
const after=`DO $install_after$
DECLARE f record; new_schema_oid oid; new_owner_oid oid:='postgres'::regrole; name text; n bigint; api_role text;
BEGIN
 SELECT * INTO STRICT f FROM (
${metadata}
 ) m;
 IF f.protected_fingerprint<>'68245e79e18ddda820a31a5c775f4e8805cf7dd04befdc388b8181ce0fa55823'
 OR f.item_count<>4656 OR f.relation_count<>173 OR f.canonical_tables<>17 OR f.patched_targets<>4
 THEN RAISE EXCEPTION 'WORKSPACE_ONLY_INSTALL_UPSTREAM_METADATA_CHANGED';END IF;
 SELECT oid INTO STRICT new_schema_oid FROM pg_namespace WHERE nspname='ravdic_workspace_pilot_private' AND nspowner=new_owner_oid;
 IF EXISTS(SELECT FROM pg_namespace x CROSS JOIN LATERAL aclexplode(coalesce(x.nspacl,acldefault('n',x.nspowner))) a WHERE x.oid=new_schema_oid AND (a.grantee<>new_owner_oid OR a.grantor<>new_owner_oid))
 OR (SELECT count(*) FROM pg_class WHERE relnamespace=new_schema_oid AND relkind='r')<>2
 OR (SELECT count(*) FROM pg_proc WHERE pronamespace=new_schema_oid)<>4
 OR (SELECT count(*) FROM pg_constraint WHERE connamespace=new_schema_oid)<>6
 OR (SELECT count(*) FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid WHERE c.relnamespace=new_schema_oid AND c.relkind='r' AND a.attnum>0 AND NOT a.attisdropped)<>6
 OR EXISTS(SELECT FROM pg_policy q JOIN pg_class c ON c.oid=q.polrelid WHERE c.relnamespace=new_schema_oid)
 OR EXISTS(SELECT FROM pg_class c WHERE c.relnamespace=new_schema_oid AND c.relkind IN('r','p','v','m','S','f') AND (c.relkind<>'r' OR c.relowner<>new_owner_oid OR NOT c.relrowsecurity OR c.relforcerowsecurity OR c.relname NOT IN('control','pilot_accounts')))
 OR EXISTS(SELECT FROM pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a WHERE c.relnamespace=new_schema_oid AND c.relkind='r' AND (a.grantee<>new_owner_oid OR a.grantor<>new_owner_oid))
 OR EXISTS(SELECT FROM pg_proc x WHERE x.pronamespace=new_schema_oid AND (x.proowner<>new_owner_oid OR NOT x.prosecdef OR x.proconfig IS DISTINCT FROM ARRAY['search_path=""']::text[] OR x.oid NOT IN('ravdic_workspace_pilot_private.pilot_applies(uuid)'::regprocedure,'ravdic_workspace_pilot_private.assert_isolated()'::regprocedure,'ravdic_workspace_pilot_private.assert_current_owner(uuid)'::regprocedure,'ravdic_workspace_pilot_private.assert_service_owner(uuid,uuid,text)'::regprocedure)))
 OR EXISTS(SELECT FROM pg_proc x CROSS JOIN LATERAL aclexplode(coalesce(x.proacl,acldefault('f',x.proowner))) a WHERE x.pronamespace=new_schema_oid AND (a.grantee<>new_owner_oid OR a.grantor<>new_owner_oid))
 OR NOT EXISTS(SELECT FROM pg_constraint c WHERE c.conrelid='ravdic_workspace_pilot_private.pilot_accounts'::regclass AND c.contype='f' AND c.confrelid='auth.users'::regclass AND c.confdeltype='c')
 THEN RAISE EXCEPTION 'WORKSPACE_ONLY_INSTALL_NEW_OBJECT_ACL_OR_SHAPE_DRIFT';END IF;
 FOREACH api_role IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF has_schema_privilege(api_role,new_schema_oid,'USAGE,CREATE') OR EXISTS(SELECT FROM pg_class c WHERE c.relnamespace=new_schema_oid AND c.relkind='r' AND has_table_privilege(api_role,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN'))
  OR EXISTS(SELECT FROM pg_proc x WHERE x.pronamespace=new_schema_oid AND has_function_privilege(api_role,x.oid,'EXECUTE'))
  THEN RAISE EXCEPTION 'WORKSPACE_ONLY_INSTALL_NEW_OBJECT_EXPOSED';END IF;
 END LOOP;
 IF (SELECT count(*) FROM ravdic_workspace_pilot_private.control)<>1 OR NOT EXISTS(SELECT FROM ravdic_workspace_pilot_private.control WHERE singleton AND mode='disabled') OR EXISTS(SELECT FROM ravdic_workspace_pilot_private.pilot_accounts)
 THEN RAISE EXCEPTION 'WORKSPACE_ONLY_INSTALL_NOT_DISABLED';END IF;
 PERFORM ravdic_workspace_pilot_private.assert_isolated();
 FOREACH name IN ARRAY ARRAY['control','delete_objects','delete_tickets','heads','legacy_dispatches','metadata_receipts','pilot_accounts','retired_requests','retired_research_calls','turns','upload_batches','upload_items','workspace_heads','workspace_import_batches','workspace_import_map','workspace_receipts','workspace_tombstones'] LOOP
  EXECUTE format('SELECT count(*) FROM ravdic_shared_route_private.%I',name) INTO n;
  IF n<>(CASE WHEN name='control' THEN 1 ELSE 0 END) THEN RAISE EXCEPTION 'WORKSPACE_ONLY_INSTALL_CANONICAL_DATA_CHANGED';END IF;
 END LOOP;
 RAISE NOTICE 'WORKSPACE_ONLY_GUARDED_DISABLED_INSTALL_READY';
END $install_after$;
`;
const anchor="SET LOCAL statement_timeout='60s';\n";
if(review.split(anchor).length!==2)throw Error("review setup drift");
const output=review.replace(/^--[^\n]*\n--[^\n]*\nBEGIN;\n/,()=>"-- Exact guarded disabled workspace-only installer; no pilot activation, enrollment, import or API grants.\nBEGIN;\nSET TRANSACTION ISOLATION LEVEL REPEATABLE READ;\n")
 .replace(anchor,()=>anchor+before).replace(/ROLLBACK;\n$/,()=>after+"COMMIT;\n");
if(output.match(/^BEGIN;/gm)?.length!==1||output.match(/^COMMIT;/gm)?.length!==1||output.match(/^ROLLBACK;/gm)||!output.endsWith("COMMIT;\n"))throw Error("installer transaction drift");
process.stdout.write(output);
