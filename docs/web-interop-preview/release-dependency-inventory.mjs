import {readFileSync,existsSync} from 'node:fs';
import {resolve,dirname,relative} from 'node:path';
import {execFileSync} from 'node:child_process';
const root=resolve(process.cwd()),docs='docs/web-interop-preview/';
const groups={
 ordinaryBranch:'chat-branch-pending-test.sql',
 ordinaryProjectCopy:'project-file-copy-intent-ordinary-test.sql',
 nativeProjectCopy:'project-file-copy-intent-native-test.sql',
 nativeParticipantMemory:'multi-participant-memory-test.sql',
 pairedActualAuthFile:'real-project-file-paired-bootstrap.sql',
 gallerySync:'gallery-sync-v2-test.sql',
 galleryProof:'gallery-storage-proof-test.sql',
 galleryActualAuth:'real-gallery-sync-bootstrap.sql',
 workspaceReceipt:'canonical-workspace-receipt-v2-test.sql',
 temporaryChat:'shared-temporary-chat-test.sql',
 quickWallet:'quick-chat-wallet-bridge-fixture.sql',
 tavily:'tavily-usage-evidence-test.sql',
};
const gitBlob=p=>execFileSync('git',['hash-object',p],{encoding:'utf8'}).trim();
const tracked=new Set(execFileSync('git',['ls-files'],{encoding:'utf8'}).trim().split('\n'));
function generated(p){const names=[p.replace(/-install-fixture\.sql$/,'-draft.sql'),p.replace(/-fixture\.sql$/,'-draft.sql'),p.replace(/-fixture\.sql$/,'-candidate.sql')];return names.filter(x=>x!==p&&tracked.has(x));}
function visit(path,state){
 if(state.seen.has(path))return;state.seen.add(path);
 if(!tracked.has(path)||!existsSync(path)){const choices=generated(path);state.missing.push({path,possibleSources:choices,automaticResolution:false});for(const c of choices)visit(c,state);return;}
 const body=readFileSync(path,'utf8');
 for(const m of body.matchAll(/^\\i(r)?[ \t]+([^\r\n]+)$/gm)){
  const include=m[2].trim().replace(/^['"]|['"]$/g,'');
  if(include.startsWith('/')||include.includes(':')||include.includes('$')){state.external.push({from:path,include});continue;}
  const abs=resolve(m[1]?dirname(resolve(root,path)):root,include),rel=relative(root,abs);
  if(rel.startsWith('..')){state.external.push({from:path,include});continue;}visit(rel,state);
 }
 const terminal=body.trimEnd().match(/\b(COMMIT|ROLLBACK);$/i)?.[1]?.toUpperCase()??'none';
 state.order.push({path,blob:gitBlob(path),transactionEnd:terminal,category:/\/(?:supabase\/)?drafts\//.test('/'+path)?'draft':/(?:-candidate|-draft|-core)\.sql$/.test(path)?'candidate':'fixture_or_review'});
}
let out={warning:'Disposable test import graph only. Not a migration plan; never run against production.',groups:{}};
for(const [group,entry] of Object.entries(groups)){const state={seen:new Set(),order:[],missing:[],external:[]};visit(docs+entry,state);out.groups[group]={entry,order:state.order,missing:state.missing,external:state.external};}
console.log('RELEASE_DEPENDENCY_REVIEW_START');console.log(JSON.stringify(out));console.log('RELEASE_DEPENDENCY_REVIEW_END');
