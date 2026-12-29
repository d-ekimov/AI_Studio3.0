import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
const base='https://d-ekimov.github.io/AI_Studio3.0/';
const paths=["account-cloud-preview-ui.mjs","cloud-gallery-preview-ui.mjs","cloud-gallery-preview.mjs","docs/web-interop-preview/cloud-read-preview.mjs","docs/web-interop-preview/profile-read-preview.mjs","docs/web-interop-preview/wallet-read-preview.mjs","mobile-cloud-read-ui.mjs","owner-preview-bootstrap.mjs","owner-preview.css","owner-preview.html","owner-web-pilot.mjs","web-text-catalog-preview.mjs","web-text-catalog-ui.mjs","index.html","auth.html","profile.html","service-worker.js","docs/web-interop-preview/legacy-envelope-reader-v2.mjs","docs/web-interop-preview/legacy-envelope-ui-v2.mjs"];
const hash=x=>createHash('sha256').update(x).digest('hex');
const expected=await Promise.all(paths.map(async p=>[p,hash(await readFile(p))]));
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
let ok=false;
for(let i=0;i<28;i++){try{const result=await Promise.all(expected.map(async([p,want])=>{const res=await fetch(base+p,{redirect:'error',cache:'no-store',signal:AbortSignal.timeout(10000)});const got=res.ok?hash(Buffer.from(await res.arrayBuffer())):null;return [p,res.status,got===want];}));if(result.every(x=>x[1]===200&&x[2])){console.log(JSON.stringify(result));ok=true;break;}console.log('Pages publishing, remaining mismatches:',JSON.stringify(result.filter(x=>x[1]!==200||!x[2])));}catch(e){console.log('Pages connection pending:',e.name);}await sleep(15000);}
assert.ok(ok,'Exact new and unchanged static files not served');console.log('OWNER_LEGACY_WEB_LIVE_STATIC_EXACT_PASS');
