import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {gzipSync} from 'node:zlib';
import {readFile} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
const path='docs/web-interop-preview/legacy-envelope-reader-v2.mjs';
const old=execFileSync('git',['show','a8cd71c12d12b7b833b2a5571405a5316269a410:'+path]);
const fresh=await readFile(path),owner='10000000-0000-4000-8000-000000000001',id='20000000-0000-4000-8000-000000000001',mid='30000000-0000-4000-8000-000000000001',date='2026-01-01T00:00:00Z';
const literal='Synthetic history. '.repeat(400);
const data={state:'ready',version:2,readOnly:true,chat:{id,title:'Fixture',model:'fixture',created_at:date,updated_at:date},messages:[{id:mid,chat_id:id,role:'user',content:literal,created_at:date,attachments:[],research_job_id:null,citations:[]}]};
const wire=gzipSync(JSON.stringify(data));
const listen=async handler=>{const s=createServer(handler);await new Promise(r=>s.listen(0,'127.0.0.1',r));return s;};
const page=await listen((q,res)=>{if(q.url==='/old.mjs'||q.url==='/new.mjs'){res.writeHead(200,{'content-type':'application/javascript'});res.end(q.url==='/old.mjs'?old:fresh);}else{res.writeHead(200,{'content-type':'text/html'});res.end('<!doctype html><title>Fixture</title>');}});
const origin='http://127.0.0.1:'+page.address().port;
const api=await listen((q,res)=>{const cors={'access-control-allow-origin':origin,'access-control-allow-methods':'POST, OPTIONS','access-control-allow-headers':'apikey, authorization, content-type, accept'};
 if(q.method==='OPTIONS'){res.writeHead(204,cors);return res.end();}
 if(q.method!=='POST'||!q.url.endsWith('ai_legacy_chat_envelope_v2')){res.writeHead(404,cors);return res.end();}
 q.resume();res.writeHead(200,{...cors,'content-type':'application/json','content-encoding':'gzip','content-length':wire.length});res.end(wire);
});
const apiOrigin='http://127.0.0.1:'+api.address().port;
const port=Number(process.env.RAVDIC_CDP_PORT??'9223');if(!Number.isInteger(port)||port<1024||port>65535)throw Error('Invalid local browser port');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));const pause=async fn=>{for(let i=0;i<80;i++){try{const v=await fn();if(v)return v;}catch{}await sleep(250);}throw Error('Browser state not reached');};
let ws;
try{
const target=await pause(async()=>{const a=await fetch('http://127.0.0.1:'+port+'/json/list',{signal:AbortSignal.timeout(1500)}).then(r=>r.json());return a.find(x=>x.type==='page'&&x.webSocketDebuggerUrl);});
ws=new WebSocket(target.webSocketDebuggerUrl);await new Promise((resolve,reject)=>{const timer=setTimeout(()=>reject(Error('Browser websocket open timeout')),5000);ws.addEventListener('open',()=>{clearTimeout(timer);resolve();},{once:true});ws.addEventListener('error',()=>{clearTimeout(timer);reject(Error('Browser websocket open error'));},{once:true});});
let n=0;const pending=new Map();
const failAll=()=>{for(const p of pending.values()){clearTimeout(p.timer);p.reject(Error('Browser websocket closed'));}pending.clear();};
ws.addEventListener('close',failAll);ws.addEventListener('error',failAll);
ws.addEventListener('message',({data})=>{const r=JSON.parse(data);const p=pending.get(r.id);if(p){clearTimeout(p.timer);pending.delete(r.id);r.error?p.reject(Error(r.error.message)):p.resolve(r.result);}});
const call=(method,params={})=>new Promise((resolve,reject)=>{const id=++n;const timer=setTimeout(()=>{pending.delete(id);reject(Error('CDP timeout: '+method));},15000);pending.set(id,{resolve,reject,timer});try{ws.send(JSON.stringify({id,method,params}));}catch(e){clearTimeout(timer);pending.delete(id);reject(e);}});
await call('Page.navigate',{url:origin});await pause(async()=>{const x=await call('Runtime.evaluate',{expression:'document.title',returnByValue:true});return x.result.value==='Fixture';});
const expression='('+ (async function(payload){
 const client={supabaseUrl:'https://fixture.supabase.co',supabaseKey:'sb_publishable_fixture',auth:{getSession:async()=>({data:{session:{user:{id:payload.owner},access_token:'synthetic-token'}}}),getUser:async()=>({data:{user:{id:payload.owner}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1',nextLevel:'aal1'}})}}};
 const observed=[];const fetcher=async(url,init)=>{const r=await fetch(payload.apiOrigin+new URL(url).pathname,init);observed.push({encoding:r.headers.get('content-encoding'),length:r.headers.get('content-length')});return r;};
 const old=await import('/old.mjs'),fresh=await import('/new.mjs');const a=await old.createLegacyEnvelopeReader(client,{enabled:true,fetcher}).read(payload.id),b=await fresh.createLegacyEnvelopeReader(client,{enabled:true,fetcher}).read(payload.id);return {oldState:a.state,newState:b.state,contentMatches:b.data?.messages?.[0]?.content===payload.literal,observed};
}).toString()+')('+JSON.stringify({owner,id,apiOrigin,literal})+')';
const result=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(result.exceptionDetails)throw Error('Browser fixture evaluation failed: '+result.exceptionDetails.text);const v=result.result.value;
assert.equal(v.observed.length,2);assert.ok(v.observed.every(x=>x.encoding===null&&Number(x.length)===wire.length));assert.notEqual(v.oldState,'ok');assert.equal(v.newState,'ok');assert.equal(v.contentMatches,true);
console.log('LEGACY_REAL_BROWSER_CORS_GZIP_HIDDEN_ENCODING_REPRO_AND_FIX_PASS',JSON.stringify({wireBytes:wire.length,decodedBytes:Buffer.byteLength(JSON.stringify(data)),oldState:v.oldState,newState:v.newState}));
}finally{ws?.close();api.closeAllConnections();page.closeAllConnections();api.close();page.close();}
