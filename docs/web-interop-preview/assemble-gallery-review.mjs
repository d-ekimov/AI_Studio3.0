import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
const root=dirname(fileURLToPath(import.meta.url));
if(process.argv.length!==2)throw Error('Review builder accepts no deployment arguments');
const manifest=JSON.parse(readFileSync(join(root,'gallery-review-source-manifest.json'),'utf8'));
if(manifest.length!==3)throw Error('review manifest count');
const chunks=[];
for(const x of manifest){
 if(!/^[a-z0-9-]+\.sql$/.test(x.file)||! /^[a-f0-9]{40}$/.test(x.blob))throw Error('invalid review manifest');
 const path=join(root,x.file),source=readFileSync(path,'utf8');
 if(execFileSync('git',['hash-object',path],{encoding:'utf8'}).trim()!==x.blob)throw Error('draft source drift '+x.file);
 const begins=[...source.matchAll(/^BEGIN;[ \t]*$/gm)],ends=[...source.matchAll(/^ROLLBACK;[ \t]*$/gm)];
 if(begins.length!==1||ends.length!==1||!source.trimEnd().endsWith('ROLLBACK;')||begins[0].index>ends[0].index)throw Error('unexpected transaction structure '+x.file);
 chunks.push('-- Exact reviewed source: '+x.file+' Git blob '+x.blob+'\n'+source.slice(0,begins[0].index)+source.slice(begins[0].index+begins[0][0].length,ends[0].index));
}
console.log("BEGIN;\nSET LOCAL lock_timeout='3s';\nSET LOCAL statement_timeout='60s';\n"+
 `DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_media_gallery_private.assets) OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='ai-studio-private-gallery') THEN RAISE EXCEPTION 'Existing gallery data requires separate protected review';END IF;
 END $f$;\n`+chunks.join('\n')+
 `\nDO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_media_gallery_private.control WHERE sync_read_ready OR sync_write_ready) OR EXISTS(SELECT 1 FROM ravdic_media_gallery_private.assets)
 OR has_function_privilege('authenticated','public.ai_gallery_sync_capability_v2(uuid)','execute')
 OR has_function_privilege('service_role','public.ai_gallery_worker_begin_v2(uuid,uuid,text,text,integer,uuid)','execute')
 THEN RAISE EXCEPTION 'New gallery must remain disabled and ungranted';END IF;
 END $f$;
 ROLLBACK;`.trim());
