import {readFileSync} from "node:fs";
import {createHash} from "node:crypto";
import {execFileSync} from "node:child_process";
import {fileURLToPath} from "node:url";
const read=n=>readFileSync(new URL(n,import.meta.url),"utf8");
const check=(n,expected)=>{const s=read(n),b=createHash("sha1").update("blob "+Buffer.byteLength(s)+"\0").update(s).digest("hex");if(b!==expected)throw Error("exact 217 source drift "+n);return s;};
const a=check("canonical-workspace-v2-candidate.sql","4c69c89e90acaeb6b808f9190ba972409bbeb52a"),b=check("canonical-workspace-import-v2-candidate.sql","6ac516e0efd0fcd669cee8d387e40897a016ef54");
const review=check("workspace-only-pilot-gate-review.sql","f09208f3b69c4445b7d0b08c349f662b082ad104");
const signatures=["ravdic_shared_route_private.workspace_owner(uuid)","public.ai_shared_workspace_capability_v2(uuid)","public.ai_shared_workspace_enroll_v2(uuid,uuid,text,boolean)","public.ai_shared_workspace_import_v2(uuid,bigint,uuid,uuid,text,text,text,boolean)"];
const hashes=["2b17adae9e47068bd53b05b4dfc38992","83a4b709705a1120799e9054426db832","05cb247fe379b0d7c07b0872ce7330ff","12f452b6020f90fb94b0ad16046a2a3f"];
const installed=execFileSync(process.execPath,[fileURLToPath(new URL("assemble-workspace-only-guarded-disabled-install.mjs",import.meta.url))],{encoding:"utf8"});
const once=(s,x,y)=>{if(s.split(x).length!==2)throw Error("anchor drift");return s.replace(x,()=>y);};
const matches=[...review.matchAll(/\('([^']+)',\n\s*E?'((?:[^']|'')*)',\n\s*E?'((?:[^']|'')*)'\)/g)];
if(matches.length!==4||matches.some((m,i)=>m[1]!==signatures[i]))throw Error("patch mapping drift");
const decode=s=>s.replaceAll("''","'").replaceAll("\\n","\n");
const q=s=>"$reverse_body$"+s+"$reverse_body$";
let rows=[];
for(let i=0;i<4;i++){const name=signatures[i].split("(")[0],s=i===3?b:a,start=s.indexOf("CREATE FUNCTION "+name+"("),end=s.indexOf("END $f$;",start);if(start<0||end<0)throw Error("source definition absent");const definition=s.slice(start,end+"END $f$;".length),body=definition.split("$f$")[1];if(!body||definition.split("$f$").length!==3||definition.includes("$reverse_body$"))throw Error("function shape");const patched=once(body,decode(matches[i][2]),decode(matches[i][3]));rows.push("('"+signatures[i]+"','"+hashes[i]+"',"+q(body)+","+q(patched)+")");}
const meta=read("workspace-only-install-metadata.sql").trim().replace(/;$/,"");
const post=installed.match(/DO \$install_after\$[\s\S]*?END \$install_after\$;/)?.[0];
const locks=installed.match(/^LOCK TABLE ravdic_shared_route_private\.control,.* IN SHARE MODE;$/m)?.[0];
if(!post||!locks||!installed.endsWith("COMMIT;\n"))throw Error("226 guarded source drift");
const sql=`-- Scoped reversal before activation only; exact baseline bodies, no data export.
BEGIN;
SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='60s';
DO $role$ BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'SCOPED_REVERSE_WRONG_ROLE';END IF;END $role$;
${locks}
LOCK TABLE ravdic_workspace_pilot_private.control,ravdic_workspace_pilot_private.pilot_accounts IN ACCESS EXCLUSIVE MODE;
${post}
DO $reverse$
DECLARE x record;p record;old_def text;
BEGIN
 FOR x IN SELECT * FROM (VALUES ${rows.join(",\n")}) AS targets(signature,digest,original_body,expected_patched) LOOP
  SELECT p0.* INTO STRICT p FROM pg_proc p0 WHERE p0.oid=to_regprocedure(x.signature);
  IF p.prosrc IS DISTINCT FROM x.expected_patched OR pg_get_userbyid(p.proowner)<>'postgres' THEN RAISE EXCEPTION 'SCOPED_REVERSE_BODY_DRIFT %',x.signature;END IF;
  old_def:=pg_get_functiondef(p.oid);
  IF length(old_def)-length(replace(old_def,p.prosrc,''))<>length(p.prosrc) THEN RAISE EXCEPTION 'SCOPED_REVERSE_ANCHOR_DRIFT';END IF;
  EXECUTE replace(old_def,p.prosrc,x.original_body);
  IF md5(pg_get_functiondef(p.oid)) IS DISTINCT FROM x.digest OR NOT EXISTS(SELECT FROM pg_proc z WHERE z.oid=p.oid AND z.prosrc=x.original_body AND z.proacl IS NOT DISTINCT FROM p.proacl AND z.proowner=p.proowner AND z.proconfig IS NOT DISTINCT FROM p.proconfig AND z.prosecdef=p.prosecdef AND z.provolatile=p.provolatile) THEN RAISE EXCEPTION 'SCOPED_REVERSE_DEFINITION_OR_ACL_DRIFT %',x.signature;END IF;
 END LOOP;
END $reverse$;
DROP FUNCTION ravdic_workspace_pilot_private.assert_current_owner(uuid);
DROP FUNCTION ravdic_workspace_pilot_private.assert_service_owner(uuid,uuid,text);
DROP FUNCTION ravdic_workspace_pilot_private.assert_isolated();
DROP FUNCTION ravdic_workspace_pilot_private.pilot_applies(uuid);
DROP TABLE ravdic_workspace_pilot_private.pilot_accounts;
DROP TABLE ravdic_workspace_pilot_private.control;
DROP SCHEMA ravdic_workspace_pilot_private;
DO $final$
DECLARE f record;
BEGIN
 SELECT * INTO STRICT f FROM (${meta}) m;
 IF f.full_fingerprint<>'ffe84f73db5c1eaf21e004c14475fa3dd3528c32fe07360ac5cc96cfe9d76d96' OR f.protected_fingerprint<>'68245e79e18ddda820a31a5c775f4e8805cf7dd04befdc388b8181ce0fa55823' OR f.item_count<>4656 OR f.relation_count<>173 OR f.canonical_tables<>17 OR f.patched_targets<>4 OR to_regnamespace('ravdic_workspace_pilot_private') IS NOT NULL THEN RAISE EXCEPTION 'SCOPED_REVERSE_BASELINE_DRIFT';END IF;
 RAISE NOTICE 'WORKSPACE_SCOPED_REVERSE_EXACT_BASELINE';
END $final$;
ROLLBACK;
`;
process.stdout.write(sql);
