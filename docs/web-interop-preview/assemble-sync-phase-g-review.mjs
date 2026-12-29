import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
import {patchMultiCreate,patchMultiDelete} from './shared-multi-bridge-patch.mjs';
import {patchNativeMultiRichSnapshot} from './shared-native-multi-rich-snapshot-patch.mjs';
const root=dirname(fileURLToPath(import.meta.url));
if(process.argv.length!==2)throw Error('Review builder accepts no deployment arguments');
let a=execFileSync(process.execPath,[join(root,'assemble-sync-phase-f-review.mjs')],{encoding:'utf8'});
if(!a.endsWith('ROLLBACK;\n')||a.match(/^ *ROLLBACK;/gm).length!==1)throw Error('phase F rollback guard');a=a.replace(/ROLLBACK;\n$/,'');
const manifest=JSON.parse(readFileSync(join(root,'sync-phase-g-source-manifest.json'),'utf8'));
if(manifest.length!==8)throw Error('review manifest count');
const chunks=[];
for(const x of manifest){
 if(!/^[a-z0-9-]+\.sql$/.test(x.file)||! /^[a-f0-9]{40}$/.test(x.blob)||!['COMMIT','none'].includes(x.end))throw Error('invalid review manifest');
 const path=join(root,x.file),source=readFileSync(path,'utf8');
 if(execFileSync('git',['hash-object',path],{encoding:'utf8'}).trim()!==x.blob)throw Error('draft source drift '+x.file);
 let body=source;
 const begins=[...source.matchAll(/^BEGIN;[ \t]*$/gm)],ends=[...source.matchAll(/^COMMIT;[ \t]*$/gm)];
 if(x.end==='none'){if(begins.length||ends.length)throw Error('unexpected transaction structure '+x.file);}
 else{if(begins.length!==1||ends.length!==1||!source.trimEnd().endsWith('COMMIT;'))throw Error('unexpected transaction structure '+x.file);body=source.slice(0,begins[0].index)+source.slice(begins[0].index+begins[0][0].length,ends[0].index);}
 chunks.push('-- Exact reviewed source: '+x.file+' Git blob '+x.blob+'\n'+body);
}
const basePath=join(root,'../../supabase/drafts/041_multi_stabilization.sql'),source=readFileSync(basePath,'utf8');
if(execFileSync('git',['hash-object',basePath],{encoding:'utf8'}).trim()!=="b7af1ab7507597648d996f135034ac584c7db003")throw Error('native baseline drift');
const first=source.indexOf('create or replace function public.multi_041_create('),last=source.indexOf('create or replace function public.multi_041_step(',first),d0=source.indexOf('create or replace function public.multi_041_delete('),d1=source.indexOf('create or replace function public.multi_041_version(',d0);
if(first<0||last<=first||d0<0||d1<=d0)throw Error('native public source boundary');
const create=patchNativeMultiRichSnapshot(patchMultiCreate(source.slice(first,last))),del=patchMultiDelete(source.slice(d0,d1));
console.log(a+'\n'+"CREATE TEMP TABLE ravdic_native_g_review_guard(signature text PRIMARY KEY,oid_before oid,acl aclitem[],owner_oid oid,config text[],vol \"char\",sec boolean) ON COMMIT DROP;\nDO $f$ DECLARE target record;p oid;BEGIN\n FOR target IN SELECT * FROM (VALUES ('multi_041_create(uuid, uuid, uuid, uuid, jsonb)','f749c2ebc2eaba4b1e42153c85627f55','v',false),('multi_041_delete(uuid, uuid[])','95ba9b6efd701bb7544b80f1bdd6b07c','v',false),('multi_041_list(uuid, text, timestamp with time zone, uuid, uuid, boolean, integer)','4ec49ec429c9901e333d5bec1b5bdd3d','s',false),('multi_041_restore(uuid, uuid, uuid, bigint, integer)','f443f9d64546847b77bdd4721d0d8e8d','s',false)) AS expected(signature,hash,vol,sec)\n LOOP\n p:=to_regprocedure('public.'||target.signature);\n IF p IS NULL OR md5(pg_get_functiondef(p)) IS DISTINCT FROM target.hash OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=p AND pg_get_userbyid(proowner)='postgres' AND prosecdef=target.sec AND provolatile::text=target.vol) OR has_function_privilege('authenticated',p,'execute') OR has_function_privilege('anon',p,'execute') OR NOT has_function_privilege('service_role',p,'execute') THEN RAISE EXCEPTION 'Reviewed native definition or ACL drift %',target.signature;END IF;\n INSERT INTO pg_temp.ravdic_native_g_review_guard SELECT target.signature,p,proacl,proowner,proconfig,provolatile,prosecdef FROM pg_proc WHERE oid=p;\n END LOOP;\nEND $f$;"+'\n'+chunks.join('\n')+'\n'+create+'\n'+del+'\n'+"DO $f$ BEGIN\n IF EXISTS(SELECT 1 FROM pg_temp.ravdic_native_g_review_guard g LEFT JOIN pg_proc p ON p.oid=g.oid_before WHERE p.oid IS NULL OR p.proacl IS DISTINCT FROM g.acl OR p.proowner<>g.owner_oid OR p.proconfig IS DISTINCT FROM g.config OR p.provolatile<>g.vol OR p.prosecdef<>g.sec) THEN RAISE EXCEPTION 'Native function identity or ACL drift';END IF;\n IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE mode<>'disabled' OR multi_bridge_ready OR native_multi_attachments_ready OR native_multi_upload_ready)\n OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.multi_bridge) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_multi_batches) THEN RAISE EXCEPTION 'Phase G must remain disabled and empty';END IF;\nEND $f$;"+'\nROLLBACK;');
