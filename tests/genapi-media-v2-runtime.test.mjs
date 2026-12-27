import test from "node:test";
import assert from "node:assert/strict";
import {createHandler} from "../supabase/functions/genapi/index.ts";
const owner="00000000-0000-4000-8000-000000000001",other="00000000-0000-4000-8000-000000000002";
const origin="https://studio.example.com",secret="fixture-secret-never-return";
const body={action:"media-v2",model:"video",mode:"text",prompt:"A calm scene",duration:3};
const envEnabled={GENAPI_MEDIA_V2_ENABLED:"true",GENAPI_MEDIA_V2_OWNER_IDS:owner,GENAPI_MEDIA_V2_MODELS:"gemini-omni-flash-1-2,eleven-v4",GENAPI_MEDIA_V2_MAX_ESTIMATE_RUB:"1000"};
const response=(x,status=200)=>new Response(JSON.stringify(x),{status,headers:{"Content-Type":"application/json"}});
function fixture({env={},user=owner,factors=[],aal="aal1",balance=5000,clock={value:100000},upstream}={}){
 const values={GENAPI_API_KEY:secret,GENAPI_ALLOWED_USER_IDS:owner+","+other,GENAPI_ALLOWED_ORIGINS:origin,SUPABASE_URL:"https://project.supabase.co",SUPABASE_ANON_KEY:"fixture-anon",...env};
 const calls=[];
 const handler=createHandler({env:k=>values[k],now:()=>clock.value,fetcher:async(url,init)=>{
   if(url.endsWith("/auth/v1/user"))return response({id:user,factors});
   const path=url.split("/api/v1/")[1];calls.push({path,method:init.method,body:init.body?JSON.parse(init.body):null});
   if(upstream)return upstream(path,init);
   if(path==="user")return response({name:"PERSONAL-NAME",email:"PRIVATE-EMAIL",balance});
   if(path.startsWith("request/get/"))return response({id:123,status:"success",cost:"21",result:["https://cdn.example.com/result.mp4?signature=valid"]});
   return response({request_id:123,model:path.split("/").at(-1)});
 }});
 async function req(payload,{auth=true}={}){
  const headers={"Content-Type":"application/json",Origin:origin};if(auth)headers.Authorization="Bearer head."+Buffer.from(JSON.stringify({aal})).toString("base64url")+".sig";
  const r=await handler(new Request("https://project.supabase.co/functions/v1/genapi",{method:"POST",headers,body:JSON.stringify(payload)}));return {status:r.status,body:await r.json()};
 }
 const quote=x=>req({...x,action:"media-quote-v2"});
 const go=async x=>{const q=await quote(x);assert.equal(q.status,200,JSON.stringify(q));return req({...x,quoteTicket:q.body.quoteTicket});};
 return {req,quote,go,calls,clock};
}
test("owner, model, cap, and flag all required; fail closed independently",async()=>{
 const cases=[{}, {...envEnabled,GENAPI_MEDIA_V2_ENABLED:"TRUE"},{...envEnabled,GENAPI_MEDIA_V2_OWNER_IDS:"*"},{...envEnabled,GENAPI_MEDIA_V2_OWNER_IDS:owner+",*"},{...envEnabled,GENAPI_MEDIA_V2_MODELS:"video"},{...envEnabled,GENAPI_MEDIA_V2_MODELS:"gemini-omni-flash-1-2,*"},{...envEnabled,GENAPI_MEDIA_V2_MAX_ESTIMATE_RUB:"1001"},{...envEnabled,GENAPI_MEDIA_V2_MAX_ESTIMATE_RUB:"NaN"},{...envEnabled,GENAPI_MEDIA_V2_MAX_ESTIMATE_RUB:""},{...envEnabled,GENAPI_MEDIA_V2_OWNER_IDS:other},{...envEnabled,GENAPI_MEDIA_V2_MODELS:"eleven-v4"}];
 for(const env of cases){
  const f=fixture({env});const cat=await f.req({action:"media-catalog-v2"});
  assert.equal(cat.body.enabled,false,JSON.stringify(env));assert.ok(cat.body.video.modes.every(m=>!m.available));assert.deepEqual(cat.body.audio.voices,[]);
  assert.equal((await f.quote(body)).status,403);assert.equal((await f.req(body)).status,403);assert.equal(f.calls.length,0);
 }
 const forbidden=fixture({env:envEnabled,user:other});assert.equal((await forbidden.quote(body)).status,403);assert.equal(forbidden.calls.length,0);
});
test("existing auth/MFA precedes quote/paid operations",async()=>{
 const f=fixture({env:envEnabled,factors:[{status:"verified"}],aal:"aal1"});
 assert.equal((await f.req({action:"media-catalog-v2"})).status,403);assert.equal((await f.quote(body)).status,403);
 assert.equal((await f.req(body,{auth:false})).status,401);assert.equal(f.calls.length,0);
 const m=fixture({env:envEnabled,factors:[{status:"verified"}],aal:"aal2"});assert.equal((await m.quote(body)).status,200);assert.equal(m.calls.length,0);
});
test("catalog and quote are no-charge, typed exact 4k, 360p default, limited duration; no file/voice fallback",async()=>{
 const f=fixture({env:envEnabled}), cat=await f.req({action:"media-catalog-v2"});
 assert.equal(cat.body.enabled,true);assert.equal(cat.body.quoteRequired,true);assert.deepEqual(cat.body.video.modes.filter(m=>m.available).map(m=>m.id),["text"]);
 assert.deepEqual(cat.body.video.resolutions,["360p","720p","1080p","4k"]);assert.equal(cat.body.audio.available,false);assert.deepEqual(cat.body.audio.voices,[]);
 const q=await f.quote(body);assert.equal(q.status,200);assert.deepEqual(q.body.estimate,{currency:"RUB",providerRub:21,appEstimateRub:22.05,estimateOnly:true,unreconciled:true});assert.equal(q.body.expiresAt,400000);
 const expensive=await f.quote({...body,duration:15,resolution:"4k"});assert.deepEqual(expensive.body.estimate,{currency:"RUB",providerRub:915,appEstimateRub:960.75,estimateOnly:true,unreconciled:true});
 for(const x of [{...body,duration:2},{...body,duration:16},{...body,resolution:"4K"},{...body,mode:"edit",videoUrl:"https://example.com/v.mp4"},{action:"media-v2",model:"audio",prompt:"text",voiceId:"Alice"},{action:"media-v2",model:"audio",prompt:"text",voiceId:"Custom"},{action:"media-v2",model:"video",mode:"image",prompt:"x",duration:3,imageId:"valid_id"}])assert.ok([400,403].includes((await f.quote(x)).status),JSON.stringify(x));
 assert.equal(f.calls.length,0);
});
test("quote ticket binds exact normalized payload and current cap; no submit without confirmation, replay, expiry or tampering",async()=>{
 const f=fixture({env:envEnabled}),q=(await f.quote(body)).body.quoteTicket;
 for(const x of [{...body},{...body,quoteTicket:q+"x"},{...body,prompt:"changed",quoteTicket:q},{...body,resolution:"720p",quoteTicket:q},{...body,duration:4,quoteTicket:q}])assert.equal((await f.req(x)).status,403);
 assert.equal(f.calls.length,0);
 const o=fixture({env:{...envEnabled,GENAPI_MEDIA_V2_OWNER_IDS:owner+","+other},user:other});
 assert.equal((await o.req({...body,quoteTicket:q})).status,403);assert.equal(o.calls.length,0);
 const capped=fixture({env:{...envEnabled,GENAPI_MEDIA_V2_MAX_ESTIMATE_RUB:"22"}});assert.equal((await capped.quote(body)).status,403);assert.equal(capped.calls.length,0);
 f.clock.value=400001;assert.equal((await f.req({...body,quoteTicket:q})).status,403);assert.equal(f.calls.length,0);
 const valid=(await f.quote(body)).body.quoteTicket;const started=await f.req({...body,quoteTicket:valid});assert.equal(started.status,200);assert.equal(started.body.modelId,"gemini-omni-flash-1-2");
 assert.deepEqual(f.calls,[{path:"user",method:"GET",body:null},{path:"networks/gemini-omni-flash-1-2",method:"POST",body:{resolution:"360p",is_sync:false,prompt:"A calm scene",duration:3,aspect_ratio:"16:9"}}]);
 assert.doesNotMatch(JSON.stringify(started),/PERSONAL-NAME|PRIVATE-EMAIL|fixture-secret|balance/);
 assert.equal((await f.req({...body,quoteTicket:valid})).status,409);assert.equal(f.calls.length,2);
});
test("private balance preflight rejects malformed and low balances with no provider submission",async()=>{
 for(const balance of [undefined,null,"1000",-1,0,41.99]){
  const f=fixture({env:envEnabled,balance:balance??null});const result=await f.go(body);assert.equal(result.status,403,JSON.stringify(balance));assert.equal(f.calls.length,1);assert.equal(f.calls[0].path,"user");assert.doesNotMatch(JSON.stringify(result),/PRIVATE-EMAIL|PERSONAL-NAME|fixture-secret/);
 }
 const f=fixture({env:envEnabled,upstream:()=>response({error:"private"},500)});assert.equal((await f.go(body)).status,503);assert.equal(f.calls.length,1);
});
test("ambiguous provider response never retried, ticket cannot be reused",async()=>{
 const f=fixture({env:envEnabled,upstream:path=>path==="user"?response({balance:5000}):Promise.reject(new Error("network"))});
 const q=(await f.quote(body)).body.quoteTicket;assert.equal((await f.req({...body,quoteTicket:q})).status,502);assert.equal(f.calls.length,2);
 assert.equal((await f.req({...body,quoteTicket:q})).status,409);assert.equal(f.calls.length,2);
});
test("legacy Recraft and status remain available with new gates off; v2 ticket restores separately after gate disabled",async()=>{
 const off=fixture();const old=await off.req({action:"media",model:"image",prompt:"cat"});assert.equal(old.status,200);assert.deepEqual(off.calls[0].body,{prompt:"cat",model:"flash",width:1024,height:1024,enable_safey_checker:true});assert.equal((await off.req({action:"status",ticket:old.body.ticket})).status,200);
 const enabled=fixture({env:envEnabled});const started=await enabled.go({...body,resolution:"4k"});assert.equal(started.status,200);assert.equal(enabled.calls[1].body.resolution,"4k");
 assert.equal((await off.req({action:"status",ticket:started.body.ticket})).status,403);
 const restored=await off.req({action:"media-status-v2",ticket:started.body.ticket});assert.equal(restored.status,200);assert.equal(restored.body.billingStatus,"unreconciled");assert.equal(restored.body.reportedCost,"21");assert.equal(restored.body.mode,"text");
});
