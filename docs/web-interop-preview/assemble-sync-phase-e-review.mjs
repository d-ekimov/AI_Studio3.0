import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
const root=dirname(fileURLToPath(import.meta.url));
if(process.argv.length!==2)throw Error('Review builder accepts no deployment arguments');
let a=execFileSync(process.execPath,[join(root,'assemble-sync-phase-d-review.mjs')],{encoding:'utf8'});
if(!a.endsWith('ROLLBACK;\n')||a.match(/^ *ROLLBACK;/gm).length!==1)throw Error('phase D rollback guard');a=a.replace(/ROLLBACK;\n$/,'');
const manifest=JSON.parse(readFileSync(join(root,'sync-phase-e-source-manifest.json'),'utf8'));
if(manifest.length!==10)throw Error('review manifest count');
const chunks=[];
for(const x of manifest){
 if(!/^[a-z0-9-]+\.sql$/.test(x.file)||! /^[a-f0-9]{40}$/.test(x.blob)||x.end!=='ROLLBACK')throw Error('invalid review manifest');
 const path=join(root,x.file),source=readFileSync(path,'utf8');
 if(execFileSync('git',['hash-object',path],{encoding:'utf8'}).trim()!==x.blob)throw Error('draft source drift '+x.file);
 const begins=[...source.matchAll(/^BEGIN;[ \t]*$/gm)],ends=[...source.matchAll(/^ROLLBACK;[ \t]*$/gm)];
 if(begins.length!==1||ends.length!==1||!source.trimEnd().endsWith('ROLLBACK;')||begins[0].index>ends[0].index)throw Error('unexpected transaction structure '+x.file);
 chunks.push('-- Exact reviewed source: '+x.file+' Git blob '+x.blob+'\n'+source.slice(0,begins[0].index)+source.slice(begins[0].index+begins[0][0].length,ends[0].index));
}
console.log(a+'\n'+chunks.join('\n')+
 `\nDO $f$ BEGIN
 IF (SELECT mode FROM ravdic_shared_route_private.control WHERE singleton) IS DISTINCT FROM 'disabled'
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE chat_memory_ready OR chat_memory_context_ready OR chat_profile_ready OR chat_branch_ready OR chat_branch_dispatch_ready OR branch_prompt_ready OR linear_system_prompt_ready OR branch_gateway_ready OR branch_client_writes_ready)
 OR EXISTS(SELECT 1 FROM ravdic_chat_memory_private.notes)
 OR EXISTS(SELECT 1 FROM ravdic_chat_profile_private.profiles)
 OR EXISTS(SELECT 1 FROM ravdic_chat_branch_private.branches)
 OR EXISTS(SELECT 1 FROM ravdic_chat_branch_private.bindings)
 THEN RAISE EXCEPTION 'Phase E must remain disabled and empty';END IF;
 END $f$;
 ROLLBACK;`.trim());
