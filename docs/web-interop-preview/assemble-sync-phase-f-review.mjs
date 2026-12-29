import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
const root=dirname(fileURLToPath(import.meta.url));
if(process.argv.length!==2)throw Error('Review builder accepts no deployment arguments');
let a=execFileSync(process.execPath,[join(root,'assemble-sync-phase-e-review.mjs')],{encoding:'utf8'});
if(!a.endsWith('ROLLBACK;\n')||a.match(/^ *ROLLBACK;/gm).length!==1)throw Error('phase E rollback guard');a=a.replace(/ROLLBACK;\n$/,'');
const manifest=JSON.parse(readFileSync(join(root,'sync-phase-f-source-manifest.json'),'utf8'));
if(manifest.length!==5)throw Error('review manifest count');
const chunks=[];
for(const x of manifest){
 if(!/^[a-z0-9-]+\.sql$/.test(x.file)||! /^[a-f0-9]{40}$/.test(x.blob)||!['COMMIT','ROLLBACK'].includes(x.end))throw Error('invalid review manifest');
 const path=join(root,x.file),source=readFileSync(path,'utf8');
 if(execFileSync('git',['hash-object',path],{encoding:'utf8'}).trim()!==x.blob)throw Error('draft source drift '+x.file);
 const begins=[...source.matchAll(/^BEGIN;[ \t]*$/gm)],ends=[...source.matchAll(new RegExp('^'+x.end+';[ \\t]*$','gm'))];
 if(begins.length!==1||ends.length!==1||!source.trimEnd().endsWith(x.end+';')||begins[0].index>ends[0].index)throw Error('unexpected transaction structure '+x.file);
 chunks.push('-- Exact reviewed source: '+x.file+' Git blob '+x.blob+'\n'+source.slice(0,begins[0].index)+source.slice(begins[0].index+begins[0][0].length,ends[0].index));
}
console.log(a+'\n'+"DO $f$ BEGIN\n IF EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name LIKE '%/project/%') OR NOT EXISTS(SELECT 1 FROM storage.buckets b WHERE id='chat-attachments' AND public IS FALSE AND file_size_limit>=10485760 AND ((to_jsonb(b)?'versioning_status' AND to_jsonb(b)->>'versioning_status'='DISABLED') OR (NOT(to_jsonb(b)?'versioning_status') AND to_regclass('storage.object_versions') IS NULL))) THEN RAISE EXCEPTION 'Existing project namespace objects or bucket drift require separate protected review';END IF;\n END $f$;"+'\n'+chunks.join('\n')+
 `\nDO $f$ BEGIN
 IF (SELECT mode FROM ravdic_shared_route_private.control WHERE singleton) IS DISTINCT FROM 'disabled'
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE project_memory_ready OR canonical_project_selection_ready OR project_files_ready)
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_memory)
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_files)
 THEN RAISE EXCEPTION 'Phase F must remain disabled and empty';END IF;
 END $f$;
 ROLLBACK;`.trim());
