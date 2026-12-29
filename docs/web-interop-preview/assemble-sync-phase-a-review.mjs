import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
const root=dirname(fileURLToPath(import.meta.url));
if(process.argv.length!==2)throw Error('Review builder accepts no deployment or commit arguments');
const manifest=JSON.parse(readFileSync(join(root,'sync-phase-a-source-manifest.json'),'utf8'));
if(manifest.length!==4)throw Error('review manifest count');
const chunks=[];
for(const x of manifest){
 if(!/^[a-z0-9-]+\.sql$/.test(x.file)||! /^[a-f0-9]{40}$/.test(x.blob))throw Error('invalid review manifest');
 const path=join(root,x.file),source=readFileSync(path,'utf8');
 if(execFileSync('git',['hash-object',path],{encoding:'utf8'}).trim()!==x.blob)throw Error('draft source drift '+x.file);
 const begins=[...source.matchAll(/^BEGIN;[ \t]*$/gm)],ends=[...source.matchAll(/^COMMIT;[ \t]*$/gm)];
 if(begins.length!==1||ends.length!==1||!source.trimEnd().endsWith('COMMIT;')||begins[0].index>ends[0].index)throw Error('unexpected transaction structure '+x.file);
 const body=source.slice(0,begins[0].index)+source.slice(begins[0].index+begins[0][0].length,ends[0].index);
 chunks.push('-- Exact reviewed source: '+x.file+' Git blob '+x.blob+'\n'+body);
}
console.log("BEGIN;\nSET LOCAL lock_timeout='3s';\nSET LOCAL statement_timeout='60s';\n"+chunks.join('\n')+
 `\nDO $f$ BEGIN
 IF (SELECT mode FROM ravdic_shared_route_private.control WHERE singleton) IS DISTINCT FROM 'disabled'
 OR (SELECT metadata_ready FROM ravdic_shared_route_private.control WHERE singleton) IS DISTINCT FROM false
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.pilot_accounts)
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.heads)
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.metadata_receipts)
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.legacy_dispatches)
 THEN RAISE EXCEPTION 'Phase A must remain disabled and empty';END IF;
 END $f$;
 ROLLBACK;`.trim());
