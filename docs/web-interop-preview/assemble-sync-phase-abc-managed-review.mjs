import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
const root=dirname(fileURLToPath(import.meta.url));
if(process.argv.length!==2)throw Error('Managed source review accepts no deploy or commit arguments');
let sql=execFileSync(process.execPath,[join(root,'assemble-sync-phase-c-review.mjs')],{encoding:'utf8'});
if(!sql.endsWith('ROLLBACK;\n')||sql.match(/^ *ROLLBACK;/gm).length!==1||sql.match(/^ *COMMIT;/gm))throw Error('exact Phase C review transaction');
const once=(text,from,to)=>{if(text.split(from).length!==2)throw Error('expected single managed source anchor: '+from);return text.replace(from,()=>to);};
const grantSchema='GRANT USAGE ON SCHEMA public,auth,ravdic_shared_route_private,ravdic_legacy_envelope_private TO ravdic_shared_writer;';
const grantUid='GRANT EXECUTE ON FUNCTION auth.uid(),ravdic_legacy_envelope_private.assert_owner(uuid) TO ravdic_shared_writer;';
sql=once(sql,grantSchema,'GRANT USAGE ON SCHEMA public,ravdic_shared_route_private,ravdic_legacy_envelope_private TO ravdic_shared_writer;');
sql=once(sql,grantUid,'GRANT EXECUTE ON FUNCTION ravdic_legacy_envelope_private.assert_owner(uuid) TO ravdic_shared_writer;');
if((sql.match(/auth\.uid\(\)/g)||[]).length!==21)throw Error('managed Auth reference count drift');
// Every writer policy uses one narrow owned-schema identity function;
// no managed-schema grant or arbitrary subject argument is introduced.
sql=sql.replaceAll('auth.uid()','ravdic_shared_route_private.request_uid()');
const after='GRANT EXECUTE ON FUNCTION ravdic_legacy_envelope_private.assert_owner(uuid) TO ravdic_shared_writer;';
sql=once(sql,after,after+`
CREATE FUNCTION ravdic_shared_route_private.request_uid() RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $uid$
 SELECT auth.uid()
$uid$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.request_uid() FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.request_uid() TO ravdic_shared_writer;
`);
const roles=['ravdic_shared_writer','ravdic_shared_settler','ravdic_shared_deleter'];
for(const role of roles){
 const create='CREATE ROLE '+role+' NOLOGIN NOINHERIT NOBYPASSRLS;';
 sql=once(sql,create,create+'\nGRANT '+role+' TO postgres WITH SET TRUE, INHERIT FALSE;');
}
const end=roles.map(role=>'REVOKE '+role+' FROM postgres GRANTED BY postgres;').join('\n')+`
DO $managed$
BEGIN
 IF EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid JOIN pg_roles g ON g.oid=m.grantor JOIN pg_roles u ON u.oid=m.member WHERE r.rolname IN('ravdic_shared_writer','ravdic_shared_settler','ravdic_shared_deleter') AND u.rolname='postgres' AND (g.rolname='postgres' OR m.set_option OR m.inherit_option))
 THEN RAISE EXCEPTION 'temporary SET membership not removed'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN('ravdic_shared_writer','ravdic_shared_settler','ravdic_shared_deleter') AND (r.rolcanlogin OR r.rolinherit OR r.rolbypassrls OR r.rolsuper OR pg_has_role('anon',r.oid,'MEMBER') OR pg_has_role('authenticated',r.oid,'MEMBER') OR pg_has_role('service_role',r.oid,'MEMBER')))
 THEN RAISE EXCEPTION 'restricted owner role drift'; END IF;
 IF has_function_privilege('authenticated','ravdic_shared_route_private.request_uid()','EXECUTE') OR has_function_privilege('anon','ravdic_shared_route_private.request_uid()','EXECUTE') OR has_function_privilege('service_role','ravdic_shared_route_private.request_uid()','EXECUTE') OR NOT has_function_privilege('ravdic_shared_writer','ravdic_shared_route_private.request_uid()','EXECUTE')
 THEN RAISE EXCEPTION 'managed identity helper ACL mismatch'; END IF;
END $managed$;
`;
sql=once(sql,'ROLLBACK;\n',end+'\nROLLBACK;\n');
let preflight=readFileSync(join(root,'sync-phase-abc-managed-preflight.sql'),'utf8').trim();
preflight=once(preflight," WHEN NOT(c.auth_usage_grant AND c.uid_execute_grant) THEN 'STOP_MANAGED_AUTH_GRANTS_REVIEW_REQUIRED'\n", '');
preflight=once(preflight," ELSE 'METADATA_GATE_PASS_NOT_INSTALL_APPROVAL' END AS state"," ELSE 'MANAGED_REVIEW_GATE_PASS_NOT_INSTALL_APPROVAL' END AS state");
if(!preflight.endsWith(';'))throw Error('preflight termination');preflight=preflight.slice(0,-1);
const guard=`DO $pre$
DECLARE outcome text;
BEGIN
 SELECT state INTO STRICT outcome FROM (${preflight}) q;
 IF outcome<>'MANAGED_REVIEW_GATE_PASS_NOT_INSTALL_APPROVAL' THEN RAISE EXCEPTION 'MANAGED_REVIEW_STOP: %',outcome; END IF;
 IF coalesce(current_setting('createrole_self_grant',true),'')<>'' THEN RAISE EXCEPTION 'MANAGED_REVIEW_STOP: role membership defaults drifted'; END IF;
END $pre$;
`;
sql=once(sql,"SET LOCAL statement_timeout='60s';\n","SET LOCAL statement_timeout='60s';\n"+guard);
if(sql.match(/^ *ROLLBACK;/gm).length!==1||sql.match(/^ *COMMIT;/gm)||!sql.endsWith('ROLLBACK;\n'))throw Error('managed review not rollback-only');
process.stdout.write(sql);
