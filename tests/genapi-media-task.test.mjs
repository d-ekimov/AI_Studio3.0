import test from "node:test";
import assert from "node:assert/strict";
import {webcrypto} from "node:crypto";
import {mediaTaskAction,mediaTaskCatalog} from "../supabase/functions/genapi/media-task-runtime.mjs";
if(!globalThis.crypto)globalThis.crypto=webcrypto;
const owner="00000000-0000-4000-8000-000000000001",other="00000000-0000-4000-8000-000000000002";
const id="a".repeat(32),id2="b".repeat(32);
const input={action:"media",model:"image",prompt:"Synthetic test"};
function fixture(){
 const values={GENAPI_MEDIA_TASKS_OWNER_IDS:owner,GENAPI_MEDIA_TASKS_ENABLED:"true",GENAPI_MEDIA_TASKS_MAX_ESTIMATE_RUB:"1000",GENAPI_MEDIA_TASKS_MODELS:"recraft-v4-1,gemini-omni-flash-1-2,eleven-v4",GENAPI_MEDIA_TASKS_IMAGE_INPUT:"true",GENAPI_MEDIA_TASKS_VERIFIED_VOICES_JSON:JSON.stringify([{id:"old",label:"Alice",value:"Alice"}])};
 const env=k=>values[k];
 const rows=new Map(),key=(u,i)=>u+":"+i,calls=[];
 const get=(u,i)=>rows.get(key(u,i))??null;
 const store={get,list:async u=>[...rows.values()].filter(r=>r.user_id===u&&!r.archived),claim:async(u,i,q,f)=>{
   if(get(u,i)||[...rows.values()].some(r=>r.user_id===u&&!r.archived&&["dispatching","unknown"].includes(r.status)&&!r.request_id))return false;
   rows.set(key(u,i),{id:i,user_id:u,kind:q.kind,model_id:q.input.slug,mode:q.input.mode,prompt:q.prompt,fingerprint:f,status:"dispatching",created_at:"2026-01-01T00:00:00Z",urls:[]});return true;
 },update:async(u,i,patch,states)=>{const r=get(u,i);if(!r||!states.includes(r.status)||r.archived)return null;Object.assign(r,patch);return r;},archive:async(u,i,reviewed)=>{const r=get(u,i);if(!r||r.status==="processing"||r.status==="unknown"&&!reviewed)return false;r.archived=true;return true;}};
 let fail=false;let mismatch=false;let balance=1000;
 const provider=async(path,payload)=>{calls.push({path,payload});if(path==="user")return {balance,private:"not returned"};if(path.startsWith("networks/")){if(fail)throw Error("synthetic transport failure");return {request_id:123};}
 return {id:mismatch?999:123,status:"success",result:["https://gen-api.storage.yandexcloud.net/output/example.png","https://unverified.test/no.png"],cost:"1.75"};};
 const call=(body,userId=owner,registered=false)=>mediaTaskAction({body,userId,registered,env,store,provider,secret:"synthetic-secret",now:()=>Date.parse("2026-01-01T00:01:00Z")});
 return {call,env,store,calls,values,setFail:()=>fail=true,setMismatch:()=>mismatch=true,setBalance:v=>balance=v};
}
test("owner catalog independently confirms only real routes; legacy voices disabled",()=>{
 const f=fixture(),cat=mediaTaskCatalog(f.env,owner,f.store);
 assert.equal(cat.image.available,true);assert.equal(cat.video.modes.find(x=>x.id==="image").available,true);
 assert.equal(cat.audio.available,false);assert.equal(mediaTaskCatalog(f.env,other,f.store).enabled,false);
 assert.equal(mediaTaskCatalog(f.env,owner,null).enabled,false);
 f.values.GENAPI_MEDIA_TASKS_ENABLED="false";assert.equal(mediaTaskCatalog(f.env,owner,f.store).enabled,false);
});
test("quote is read-only and binds owner, task ID, exact input; duplicate create cannot dispatch",async()=>{
 const f=fixture();const q=await f.call({action:"media-task-quote",id,input});assert.equal(f.calls.length,0);
 const submit={action:"media-task-create",id,input,quoteTicket:q.quoteTicket};
 await assert.rejects(f.call({...submit,id:id2}));await assert.rejects(f.call({...submit,input:{...input,prompt:"changed"}}));await assert.rejects(f.call(submit,other));
 const [a,b]=await Promise.all([f.call(submit),f.call(submit)]);
 assert.equal(a.job.id,id);assert.equal(b.job.id,id);
 assert.equal(f.calls.filter(x=>x.path.startsWith("networks")).length,1);
 const result=await f.call({action:"media-task-status",id});assert.equal(result.job.status,"success");assert.equal(result.job.requestId,"123");assert.deepEqual(result.job.urls,["https://gen-api.storage.yandexcloud.net/output/example.png"]);
 assert.equal(result.job.reportedCost,"1.75");
 assert.equal((await f.call({action:"media-task-list"})).jobs.length,1);
 await assert.rejects(f.call({action:"media-task-status",id},other));
 assert.equal((await f.call({action:"media-task-archive",id})).archived,true);
 assert.equal((await f.call({action:"media-task-list"})).jobs.length,0);
 await assert.rejects(f.call(submit));
 assert.equal(f.calls.filter(x=>x.path.startsWith("networks")).length,1);
});
test("unknown provider response stays durable; re-open and retry same ID never sends",async()=>{
 const f=fixture(),q=await f.call({action:"media-task-quote",id,input});f.setFail();
 const body={action:"media-task-create",id,input,quoteTicket:q.quoteTicket};
 assert.equal((await f.call(body)).job.status,"unknown");
 assert.equal((await f.call(body)).job.status,"unknown");
 assert.equal((await f.call({action:"media-task-status",id})).job.status,"unknown");
 const q2=await f.call({action:"media-task-quote",id:id2,input});
 await assert.rejects(f.call({...body,id:id2,quoteTicket:q2.quoteTicket}));
 assert.equal(f.calls.filter(x=>x.path.startsWith("networks")).length,1);
});
test("owner-only read check rejects wrong receipt, preserves processing; low balance no charge",async()=>{
 const f=fixture(),q=await f.call({action:"media-task-quote",id,input});
 const body={action:"media-task-create",id,input,quoteTicket:q.quoteTicket};
 f.setBalance(1);await assert.rejects(f.call(body));assert.equal(f.calls.filter(x=>x.path.startsWith("networks")).length,0);
 f.setBalance(1000);await f.call(body);f.setMismatch();const result=await f.call({action:"media-task-status",id});assert.equal(result.checkError,"status_unverified");assert.equal(result.job.status,"processing");
});
test("text and image-to-video bind exact model/options, no URL or unsupported format",async()=>{
 const f=fixture();const video={action:"media-v2",model:"video",mode:"text",prompt:"Test",duration:3,resolution:"360p",aspectRatio:"16:9"};
 const q=await f.call({action:"media-task-quote",id,input:video});assert.equal(q.estimate.providerRub,21);
 await f.call({action:"media-task-create",id,input:video,quoteTicket:q.quoteTicket});
 const call=f.calls.find(x=>x.path.startsWith("networks"));assert.equal(call.path,"networks/gemini-omni-flash-1-2");assert.equal(call.payload.is_sync,false);
 const image={...video,mode:"image",imageData:"data:image/png;base64,iVBORw0KGgoAAAAA"};delete image.aspectRatio;
 assert.equal((await f.call({action:"media-task-quote",id:id2,input:image})).estimate.providerRub,21);
 await assert.rejects(f.call({action:"media-task-quote",id:id2,input:{...image,imageData:"https://example.com/image.png"}}));
 await assert.rejects(f.call({action:"media-task-quote",id:id2,input:{...image,imageData:"data:image/jpeg;base64,iVBORw0KGgoAAAAA"}}));
});

test("GenAPI TTS is an explicit opt-in route with permanent voices and bounded quote; no substitution",async()=>{
 const f=fixture(),tts={action:"media-v2",model:"audio",audioEngine:"gen-tts",voiceId:"gen-tts-female",prompt:"Synthetic"};
 assert.equal(mediaTaskCatalog(f.env,owner,f.store).audioAlternative.available,false);
 await assert.rejects(f.call({action:"media-task-quote",id,input:tts}));assert.equal(f.calls.length,0);
 f.values.GENAPI_MEDIA_TASKS_MODELS+=",gen-tts";
 const cat=mediaTaskCatalog(f.env,owner,f.store);assert.equal(cat.audioAlternative.available,true);assert.equal(cat.audio.available,false);
 assert.equal(mediaTaskCatalog(f.env,other,f.store).audioAlternative.available,false);
 for(const bad of [{voiceId:"female_2"},{voiceId:["gen-tts-female"]},{voiceId:"__proto__"},{prompt:"x".repeat(1501)},{turbo:true},{voiceId:"alice"}]){
  await assert.rejects(f.call({action:"media-task-quote",id,input:{...tts,...bad}}));
 }
 const q=await f.call({action:"media-task-quote",id,input:tts});assert.equal(q.estimate.providerRub,0.9);assert.equal(f.calls.length,0);
 const body={action:"media-task-create",id,input:tts,quoteTicket:q.quoteTicket};
 const result=await f.call(body);assert.equal(result.job.modelId,"gen-tts");assert.equal(result.job.mode,"tts");
 assert.deepEqual(f.calls.find(x=>x.path.startsWith("networks")), {path:"networks/gen-tts",payload:{text:"Synthetic",voice_id:"female",audio_format:"mp3",speed:1,ruaccent:true,is_sync:false}});
 await f.call(body);assert.equal(f.calls.filter(x=>x.path.startsWith("networks")).length,1);
});

test("owner-only maximum quote is advertised and enforced without a paid request",async()=>{
 const f=fixture();f.values.GENAPI_MEDIA_TASKS_MAX_ESTIMATE_RUB="250";
 assert.equal(mediaTaskCatalog(f.env,owner,f.store).maxEstimateRub,250);
 assert.equal(mediaTaskCatalog(f.env,other,f.store).maxEstimateRub,null);
 const video={action:"media-v2",model:"video",mode:"text",prompt:"Synthetic",duration:5,resolution:"4k",aspectRatio:"16:9"};
 await assert.rejects(f.call({action:"media-task-quote",id,input:video}));assert.equal(f.calls.length,0);
 const quote=await f.call({action:"media-task-quote",id,input:{...video,duration:4}});
 assert.equal(quote.estimate.providerRub,244);assert.equal(f.calls.length,0);
});

const videoInput={action:"media-v2",model:"video",mode:"text",prompt:"Synthetic",duration:3,resolution:"360p",aspectRatio:"16:9"};
function reservationFixture(){
 const f=fixture();f.values.GENAPI_MEDIA_TASKS_ALL_REGISTERED="true";let stale=false,denied=false,drop=false,validated=true;let seq=0;
 const previous=f.store.claim;f.store.budgetSnapshot=async()=>({revision:seq,observed_at:"2026-01-01T00:01:00Z"});
 f.store.claimReserved=async(u,i,q,d,b,s)=>{assert.equal(q.providerRub,21);assert.ok(b>=42);assert.equal(s.revision,seq);if(stale)return {claimed:false,reason:"balance_stale"};if(denied)return {claimed:false,reason:"insufficient_balance"};const claimed=await previous(u,i,q,d);if(claimed)seq++;if(drop)f.setBalance(20);return {claimed,reason:claimed?"claimed":"task_conflict"};};
 f.store.validateReserved=async(u,i,b)=>{assert.ok(b>=42);return validated;};
 return {...f,setStale:()=>stale=true,setDenied:()=>denied=true,setDrop:()=>drop=true,setValidationFailure:()=>validated=false};
}
test("all registered media is fail-closed without a balance reservation store, nonregistered remains blocked",async()=>{
 const f=fixture();f.values.GENAPI_MEDIA_TASKS_ALL_REGISTERED="true";
 assert.equal((await f.call({action:"media-task-catalog"},other,true)).enabled,false);
 const q=await f.call({action:"media-task-quote",id,input:videoInput},other,true);
 await assert.rejects(f.call({action:"media-task-create",id,input:videoInput,quoteTicket:q.quoteTicket},other,true),e=>e.status===503);
 await assert.rejects(f.call({action:"media-task-quote",id,input:videoInput},other,false));
 assert.equal(f.calls.length,0);
});
test("insufficient video balance, stale shared balance or competing reservation never dispatch",async()=>{
 for(const setup of [f=>f.setBalance(41.99),f=>f.setStale(),f=>f.setDenied()]){
  const f=reservationFixture();setup(f);
  assert.equal((await f.call({action:"media-task-catalog"},other,true)).enabled,true);
  assert.equal((await f.call({action:"media-task-catalog"},other,false)).enabled,false);
  const q=await f.call({action:"media-task-quote",id,input:videoInput},other,true);
  await assert.rejects(f.call({action:"media-task-create",id,input:videoInput,quoteTicket:q.quoteTicket},other,true));
  assert.equal(f.calls.filter(x=>x.path.startsWith("networks/")).length,0);
 }
});
test("second fresh balance check catches a drop or invalid reserve after claim, no media POST or repeat",async()=>{
 for(const setup of [f=>f.setDrop(),f=>f.setValidationFailure()]){
  const f=reservationFixture();setup(f);
  const q=await f.call({action:"media-task-quote",id,input:videoInput},other,true);
  const submit={action:"media-task-create",id,input:videoInput,quoteTicket:q.quoteTicket};
  await assert.rejects(f.call(submit,other,true),e=>e.status===402);
  const r=await f.call(submit,other,true);assert.equal(r.job.status,"error");assert.equal(r.job.reportedCost,"0");
  assert.equal(f.calls.filter(x=>x.path.startsWith("networks/")).length,0);
 }
});
test("a verified registered user with a fresh shared reserve receives exactly one receipt",async()=>{
 const f=reservationFixture();const q=await f.call({action:"media-task-quote",id,input:videoInput},other,true);
 const submit={action:"media-task-create",id,input:videoInput,quoteTicket:q.quoteTicket};
 const a=await f.call(submit,other,true),b=await f.call(submit,other,true);
 assert.equal(a.job.requestId,"123");assert.equal(b.job.requestId,"123");assert.equal(f.calls.filter(x=>x.path.startsWith("networks/")).length,1);
 await assert.rejects(f.call({action:"media-task-status",id},owner));
});
