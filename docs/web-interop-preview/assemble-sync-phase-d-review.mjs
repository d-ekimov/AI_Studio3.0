import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
const root=dirname(fileURLToPath(import.meta.url));
if(process.argv.length!==2)throw Error('Review builder accepts no deployment arguments');
let a=execFileSync(process.execPath,[join(root,'assemble-sync-phase-c-review.mjs')],{encoding:'utf8'});
if(!a.endsWith('ROLLBACK;\n')||a.match(/^ *ROLLBACK;/gm).length!==1)throw Error('phase C rollback guard');a=a.replace(/ROLLBACK;\n$/,'');
const manifest=JSON.parse(readFileSync(join(root,'sync-phase-d-source-manifest.json'),'utf8'));
if(manifest.length!==9)throw Error('review manifest count');
const chunks=[];
for(const x of manifest){
 if(!/^[a-z0-9-]+\.sql$/.test(x.file)||! /^[a-f0-9]{40}$/.test(x.blob)||x.end!=='COMMIT')throw Error('invalid review manifest');
 const path=join(root,x.file),source=readFileSync(path,'utf8');
 if(execFileSync('git',['hash-object',path],{encoding:'utf8'}).trim()!==x.blob)throw Error('draft source drift '+x.file);
 const begins=[...source.matchAll(/^BEGIN;[ \t]*$/gm)],ends=[...source.matchAll(/^COMMIT;[ \t]*$/gm)];
 if(begins.length!==1||ends.length!==1||!source.trimEnd().endsWith('COMMIT;')||begins[0].index>ends[0].index)throw Error('unexpected transaction structure '+x.file);
 chunks.push('-- Exact reviewed source: '+x.file+' Git blob '+x.blob+'\n'+source.slice(0,begins[0].index)+source.slice(begins[0].index+begins[0][0].length,ends[0].index));
}
console.log(a+'\n'+"DO $f$ DECLARE p oid:=to_regprocedure('public.research_claim(uuid)');BEGIN\n IF p IS NULL OR md5(pg_get_functiondef(p)) IS DISTINCT FROM 'd8cbf0e9976c7b1d9b0e91a3a9901e85' OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=p AND pg_get_userbyid(proowner)='postgres' AND prosecdef AND provolatile='v') OR has_function_privilege('authenticated',p,'execute') OR has_function_privilege('anon',p,'execute') OR NOT has_function_privilege('service_role',p,'execute') THEN RAISE EXCEPTION 'Reviewed research scheduler definition or ACL drift';END IF;\n END $f$;"+'\n'+chunks.join('\n')+'\n'+"DO $f$ DECLARE p oid:=to_regprocedure('public.research_claim(uuid)');BEGIN\n IF p IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=p AND pg_get_userbyid(proowner)='postgres' AND prosecdef AND provolatile='v' AND position('ravdic_shared_route_private.research_schedulable' in prosrc)>0) OR has_function_privilege('authenticated',p,'execute') OR has_function_privilege('anon',p,'execute') OR NOT has_function_privilege('service_role',p,'execute') THEN RAISE EXCEPTION 'Research scheduler guard or ACL drift';END IF;\n IF (SELECT mode FROM ravdic_shared_route_private.control WHERE singleton) IS DISTINCT FROM 'disabled'\n OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE metadata_ready OR turn_ready OR delete_ready OR upload_ready OR workspace_ready OR research_ready OR research_answer_ready OR temp_ready OR combined_research_ready OR project_research_ready OR canonical_project_ready)\n OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings)\n OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.temporary_attempts)\n OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.canonical_project_turns)\n THEN RAISE EXCEPTION 'Phase D must remain disabled and empty';END IF;\n END $f$;"+'\nROLLBACK;');
