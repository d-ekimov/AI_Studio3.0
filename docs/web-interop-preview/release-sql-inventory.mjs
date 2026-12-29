import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
const base=process.argv[2];if(!/^[a-f0-9]{40}$/.test(base??''))throw Error('exact base SHA required');
const git=(...args)=>execFileSync('git',args,{encoding:'utf8',maxBuffer:32*1024*1024}).trimEnd();
const changed=git('diff','--name-only',base,'HEAD','--').split('\n').filter(Boolean);
const tracked=git('ls-files').split('\n').filter(Boolean);
const relevant=tracked.filter(p=>p.endsWith('.sql')&&(p.startsWith('supabase/')||p.startsWith('docs/')));
const checksum=p=>createHash('sha256').update(readFileSync(p)).digest('hex');
const sql=relevant.map(path=>{
 const body=readFileSync(path,'utf8');
 const end=body.trimEnd().match(/\b(ROLLBACK|COMMIT)\s*;$/i)?.[1]?.toUpperCase()??'none';
 const includes=[...body.matchAll(/^\\i(?:r)?\s+([^\r\n]+)$/gm)].map(x=>x[1].trim());
 const classification=path.startsWith('supabase/migrations/')?'migration':/(?:test|fixture|bootstrap|cases|rehearsal|setup|metadata)/i.test(path)?'fixture':/(?:draft|candidate|plan|schema|core)/i.test(path)?'candidate':'review';
 return {path,sha256:checksum(path),classification,transactionEnd:end,changed:changed.includes(path),includes};
});
const migrations=changed.filter(p=>p.startsWith('supabase/migrations/'));
const candidates=sql.filter(x=>x.changed&&x.classification==='candidate');
const unexpected=candidates.filter(x=>x.transactionEnd!=='ROLLBACK');
const workflows=changed.filter(p=>p.startsWith('.github/workflows/'));
const out={base,head:git('rev-parse','HEAD'),changedCount:changed.length,migrations,candidates,uncategorizedSql:sql.filter(x=>x.changed&&x.classification==='review'),candidateCount:candidates.length,fixtureCount:sql.filter(x=>x.classification==='fixture').length,nonRollbackCandidate:unexpected.map(x=>({path:x.path,end:x.transactionEnd})),changedWorkflowCount:workflows.length};
console.log('RELEASE_SQL_INVENTORY_START');console.log(JSON.stringify(out));console.log('RELEASE_SQL_INVENTORY_END');

const references={};for(const path of migrations){const basename=path.slice(path.lastIndexOf('/')+1);let out='';try{out=git('grep','-n','-F','-e',basename,'--',':!'+path);}catch(e){if(e.status!==1)throw e;}references[path]=out.split('\n').filter(Boolean).map(line=>{const m=line.match(/^(.+?):(\d+):/);return m?{path:m[1],line:Number(m[2])}:null;}).filter(Boolean);}
console.log('RELEASE_MIGRATION_REFERENCES_START');console.log(JSON.stringify(references));console.log('RELEASE_MIGRATION_REFERENCES_END');
