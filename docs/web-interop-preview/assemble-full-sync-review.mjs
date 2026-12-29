import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {dirname,join} from 'node:path';
const root=dirname(fileURLToPath(import.meta.url));
if(process.argv.length!==2)throw Error('Review builder accepts no deployment arguments');
let a=execFileSync(process.execPath,[join(root,'assemble-sync-phase-h-review.mjs')],{encoding:'utf8'});
if(!a.endsWith('ROLLBACK;\n')||a.match(/^ *ROLLBACK;/gm).length!==1)throw Error('phase H rollback guard');a=a.replace(/ROLLBACK;\n$/,'');
const path=join(root,'tavily-usage-evidence-draft.sql'),source=readFileSync(path,'utf8');
if(execFileSync('git',['hash-object',path],{encoding:'utf8'}).trim()!=="2c11c5ad5577f7f18ae3b794845ef6b16bcc13fa")throw Error('provider evidence draft drift');
const begins=[...source.matchAll(/^BEGIN;[ \t]*$/gm)],ends=[...source.matchAll(/^ROLLBACK;[ \t]*$/gm)];
if(begins.length!==1||ends.length!==1||!source.trimEnd().endsWith('ROLLBACK;'))throw Error('unexpected transaction structure');
console.log(a+'\n-- Provider reported usage evidence only, no commercial enablement.\n'+source.slice(0,begins[0].index)+source.slice(begins[0].index+begins[0][0].length,ends[0].index)+
 `\nDO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_research_usage_private.tavily_reports) OR has_function_privilege('authenticated','public.ravdic_research_tavily_report_v1(uuid,uuid,uuid,text,integer,text,integer)','execute') OR has_function_privilege('service_role','public.ravdic_research_tavily_report_v1(uuid,uuid,uuid,text,integer,text,integer)','execute') OR has_function_privilege('anon','public.ravdic_research_tavily_report_v1(uuid,uuid,uuid,text,integer,text,integer)','execute') THEN RAISE EXCEPTION 'Usage evidence must remain empty and ungranted';END IF;
 END $f$;
 ROLLBACK;`.trim());
