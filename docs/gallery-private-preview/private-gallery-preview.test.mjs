import test from 'node:test';
import assert from 'node:assert/strict';
import {createPrivateGalleryPreview} from './private-gallery-preview.mjs';
const A='10000000-0000-4000-8000-000000000001',B='10000000-0000-4000-8000-000000000002',task='1'.repeat(32),claimId='20000000-0000-4000-8000-000000000001',scope={owner:A,task,index:0,claimId};
const bytes=Uint8Array.of(137,80,78,71,13,10,26,10,0,0,0,13);
const digest=async b=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',b))).map(x=>x.toString(16).padStart(2,'0')).join('');
const source='https://api.gen-api.ru/fixture.png?token=synthetic';const sourceHash=await digest(new TextEncoder().encode(source));const sha=await digest(bytes),key=A+'/'+task+'/0/'+sha+'.png';
function fixture(){
 const f={allowed:true,calls:[],claim:{claimed:true,state:'fetching',kind:'image',sourceUrl:source,sourceHash,claimId},readRow:{objectKey:key,sha,bytes:bytes.length,mime:'image/png',kind:'image'},deletion:{state:'deleting',objectKey:key,pendingImport:false},reply:'ready'};
 f.authorize=async owner=>owner===A&&f.allowed;
 f.store={
  async beginImport(a){f.calls.push(['claim',a]);return f.claim;},
  async completeImport(a){f.calls.push(['complete',a]);return f.reply;},
  async failImport(a){f.calls.push(['failure',a]);return 'review_required';},
  async privateReadKey(a){f.calls.push(['readKey',a]);return f.readRow;},
  async beginDelete(a){f.calls.push(['beginDelete',a]);return f.deletion;},
  async completeDelete(a){f.calls.push(['completeDelete',a]);return true;}
 };
 f.privateStorage={
  async putIfAbsent(a){f.calls.push(['put',a]);return {key:a.key,sha:a.sha,bytes:a.bytes.length,mime:a.mime,private:true};},
  async read(a){f.calls.push(['read',a]);return {bytes,mime:'image/png'};},
  async removeAndConfirmAbsent(a){f.calls.push(['remove',a]);return {key:a.key,absent:true};}
 };
 f.fetcher=async(url,options)=>{f.calls.push(['fetch',url,options]);return new Response(bytes,{status:200,headers:{'content-type':'image/png','content-length':String(bytes.length)}});};
 return f;
}
const create=f=>createPrivateGalleryPreview({...f,enabled:true});
test('default disabled and wrong owner do no work',async()=>{const f=fixture();assert.equal((await createPrivateGalleryPreview(f).materialize(scope)).state,'not_enabled');assert.equal((await create(f).materialize({...scope,owner:B})).state,'denied');assert.equal(f.calls.length,0);});
test('trusted source claim, bounded signature, exact private digest key, no output URL',async()=>{
 const f=fixture(),r=await create(f).materialize(scope);assert.deepEqual(r,{state:'ready'});assert.deepEqual(f.calls.map(x=>x[0]),['claim','fetch','put','complete']);
 const fetchArgs=f.calls[1][2];assert.equal(fetchArgs.redirect,'manual');assert.equal(Object.hasOwn(fetchArgs.headers,'Authorization'),false);assert.equal(f.calls[2][1].key,key);assert.equal(f.calls[2][1].private,true);assert.equal(f.calls[2][1].sha,sha);assert.equal(f.calls[3][1].sourceHash,sourceHash);assert.ok(!JSON.stringify(r).includes('https://'));
});
test('duplicate claim and forged source hash cannot fetch or publish',async()=>{
 const f=fixture();f.claim={claimed:false,state:'ready'};assert.equal((await create(f).materialize(scope)).state,'not_claimed');assert.equal(f.calls.length,1);
 f.calls=[];f.claim={...fixture().claim,sourceHash:'0'.repeat(64)};assert.equal((await create(f).materialize(scope)).state,'unavailable');assert.deepEqual(f.calls.map(x=>x[0]),['claim','failure']);assert.equal(f.calls[1][1].noObjectVerified,true);
});
test('provider redirects are strictly allowlisted, never arbitrary private/public hosts',async()=>{
 for(const location of ['https://evil.example/attack.png','http://api.gen-api.ru/file','https://api.gen-api.ru:444/file','https://127.0.0.1/private','https://person:pass@api.gen-api.ru/file']){
  const f=fixture();f.fetcher=async()=>new Response(null,{status:302,headers:{location}});assert.equal((await create(f).materialize(scope)).state,'unavailable');assert.equal(f.calls.some(x=>x[0]==='put'),false);
 }
 const f=fixture();let n=0;f.fetcher=async(url,opts)=>{f.calls.push(['fetch',url,opts]);return ++n===1?new Response(null,{status:302,headers:{location:'https://gen-api.storage.yandexcloud.net/fixture.png'}}):new Response(bytes,{headers:{'content-type':'image/png'}});};
 assert.equal((await create(f).materialize(scope)).state,'ready');assert.equal(f.calls.filter(x=>x[0]==='fetch')[1][2].redirect,'error');
});
test('wrong MIME, bytes, declared size and redirects fail before private upload',async()=>{
 for(const response of [new Response(bytes,{headers:{'content-type':'text/html'}}),new Response(Uint8Array.from({length:12},()=>0),{headers:{'content-type':'image/png'}}),new Response(bytes,{headers:{'content-type':'image/png','content-length':'99999999'}}),new Response(bytes,{headers:{'content-type':'image/png','content-length':'13'}})]){
  const f=fixture();f.fetcher=async()=>response;assert.equal((await create(f).materialize(scope)).state,'unavailable');assert.equal(f.calls.some(x=>x[0]==='put'),false);
 }
});
test('upload ambiguity remains review, no automatic duplicate fetch or storage overwrite',async()=>{
 const f=fixture();f.privateStorage.putIfAbsent=async()=>{f.calls.push(['put']);throw Error('unknown');};
 const r=await create(f).materialize(scope);assert.equal(r.state,'review_required');assert.equal(f.calls.at(-1)[1].noObjectVerified,false);
 f.claim={claimed:false,state:'review_required'};assert.equal((await create(f).materialize(scope)).state,'not_claimed');assert.equal(f.calls.filter(x=>x[0]==='put').length,1);
});
test('private reads verify same owner/key, byte digest and no-store; revoke suppresses bytes',async()=>{
 const f=fixture(),c=create(f);let r=await c.readPrivate(scope);assert.equal(r.state,'ok');assert.deepEqual(r.bytes,bytes);assert.equal(r.headers['Cache-Control'],'private, no-store');
 f.readRow={...f.readRow,objectKey:B+'/'+task+'/0/'+sha+'.png'};assert.equal((await c.readPrivate(scope)).state,'unavailable');
 f.readRow=fixture().readRow;f.privateStorage.read=async()=>({mime:'image/png',bytes:Uint8Array.of(...bytes.slice(0,-1),14)});assert.equal((await c.readPrivate(scope)).state,'unavailable');
 f.privateStorage.read=async()=>{f.allowed=false;return{mime:'image/png',bytes};};r=await c.readPrivate(scope);assert.equal(r.state,'denied');assert.equal(Object.hasOwn(r,'bytes'),false);
});
test('deletion confirmation, pending import, matching key and actual absent proof required',async()=>{
 const f=fixture(),c=create(f);assert.equal((await c.remove(scope)).state,'consent_required');assert.equal(f.calls.length,0);
 f.deletion={state:'deleting',objectKey:null,pendingImport:true};assert.equal((await c.remove({...scope,confirmed:true})).state,'pending_import');assert.equal(f.calls.some(x=>x[0]==='remove'),false);
 f.deletion={state:'deleting',objectKey:B+'/'+task+'/0/'+sha+'.png',pendingImport:false};assert.equal((await c.remove({...scope,confirmed:true})).state,'unavailable');
 f.deletion=fixture().deletion;f.privateStorage.removeAndConfirmAbsent=async()=>({key,absent:false});assert.equal((await c.remove({...scope,confirmed:true})).state,'deleting');assert.equal(f.calls.some(x=>x[0]==='completeDelete'),false);
 f.privateStorage.removeAndConfirmAbsent=async()=>({key,absent:true});assert.equal((await c.remove({...scope,confirmed:true})).state,'deleted');assert.equal(f.calls.at(-1)[1].key,key);assert.equal(f.calls.at(-1)[1].confirmedAbsent,true);
});
