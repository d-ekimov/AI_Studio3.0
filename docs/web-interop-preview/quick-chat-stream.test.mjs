import test from "node:test";
import assert from "node:assert/strict";
import {createQuickChatHandler,parseGenapiStream} from "../../supabase/functions/ai-studio-quick-chat/worker.mjs";
const owner="11111111-1111-4111-8111-111111111111",session="22222222-2222-4222-8222-222222222222",requestId="33333333-3333-4333-8333-333333333333",claimId="44444444-4444-4444-8444-444444444444",holdId="55555555-5555-4555-8555-555555555555",receiptId="66666666-6666-4666-8666-666666666666",modelId="grok-4-6";
const token=(sub=owner,sid=session)=>"Bearer x."+Buffer.from(JSON.stringify({sub,session_id:sid,role:"authenticated",aal:"aal2",exp:Math.floor(Date.now()/1000)+600})).toString("base64url")+".x";
const request=(action="ask",extra={})=>new Request("https://fixture.invalid/quick",{method:"POST",headers:{authorization:token(),"content-type":"application/json"},body:JSON.stringify(action==="capability"?{action,...extra}:{action,modelId,requestId,question:"One synthetic question",...extra})});
const env=name=>({QUICK_CHAT_GATEWAY_ENABLED:"true",SUPABASE_URL:"https://fixture.supabase.co",SUPABASE_ANON_KEY:"fixture",GENAPI_TEXT_PILOT_USER_IDS:owner,GENAPI_TEXT_PILOT_MODELS:modelId}[name]);
const fetcher=async (url,opts)=>{
 assert.equal(url,"https://fixture.supabase.co/auth/v1/user");assert.equal(opts.headers.authorization,token());
 return Response.json({id:owner,factors:[{status:"verified"}]});
};
function response({route=modelId,missingUsage=false,missingModel=false,wrongId=false,tool=false}={}){
 const row=(delta,finish_reason=null,id="provider-fixture-1",model=route)=>({id,...(!missingModel?{model}:{}),choices:[{index:0,delta,finish_reason}]});
 const frames=[row({role:"assistant",content:"Син"}),row(tool?{tool_calls:[{}]}:{content:"тетика"},null,wrongId?"provider-fixture-2":"provider-fixture-1"),row({},"stop"),...(!missingUsage?[{id:"provider-fixture-1",model:route,choices:[],usage:{prompt_tokens:4,completion_tokens:2,total_tokens:6,prompt_tokens_details:{cached_tokens:0}}}]:[])];
 const bytes=new TextEncoder().encode(frames.map(x=>"data: "+JSON.stringify(x)+"\n\n").join("")+"data: [DONE]\n\n");
 let i=0;return new Response(new ReadableStream({pull(c){if(i>=bytes.length){c.close();return;}c.enqueue(bytes.slice(i,i+7));i+=7;}}),{headers:{"content-type":"text/event-stream"}});
}
const collect=async r=>{let chunks=[];for await(const x of parseGenapiStream(r,modelId))chunks.push(x);return chunks;};
function fixture({balance=true,streamOptions={},settle=true,revoked=false}={}){
 let reserved=false,dispatched=false,opens=0,settles=0,unknown=0,currentCalls=0;const pending=[];
 const admission={
  capability:async scope=>{assert.equal(scope.owner,owner);assert.equal(scope.session,session);return {enabled:true,billingReady:true,streamReady:true,modelIds:[modelId,"grok-4-1"]};},
  reserve:async b=>{assert.equal(b.owner,owner);assert.equal(b.route,modelId);assert.equal(b.modelId,modelId);assert.equal(b.inputBytes,new TextEncoder().encode('One synthetic question').length);assert.match(b.fingerprint,/^[0-9a-f]{64}$/);assert.equal("question" in b,false);if(!balance)return {state:"balance"};if(reserved)return {state:"claimed"};reserved=true;return {state:"admitted",claimId,holdId,route:modelId,maxTokens:512};},
  markDispatch:async b=>{assert.equal(b.holdId,holdId);assert.equal(b.claimId,claimId);if(dispatched)return {state:"unknown"};dispatched=true;return {state:"dispatching"};},
  settle:async b=>{settles++;assert.equal(b.providerId,"provider-fixture-1");assert.equal(b.usage.total_tokens,6);assert.equal(b.holdId,holdId);assert.equal("question" in b,false);return settle?{state:"settled",receiptId}:{state:"unknown"};},
  unknown:async()=>{unknown++;},
  current:async()=>{currentCalls++;return !revoked;}
 };
 const provider={open:async b=>{opens++;assert.equal(dispatched,true);assert.equal(b.route,modelId);assert.equal(b.maxTokens,512);assert.equal(b.question,"One synthetic question");return response(streamOptions);}};
 const handler=createQuickChatHandler({env,fetcher,admission,provider,keepAlive:p=>pending.push(p)});
 return {handler,counts:()=>({opens,settles,unknown,currentCalls}),pending};
}
test("strict provider decoder keeps genuine deltas, exact model/id/usage, no DONE-only success",async()=>{
 const x=await collect(response());assert.deepEqual(x.slice(0,2).map(p=>p.text),["Син","тетика"]);assert.equal(x[2].providerId,"provider-fixture-1");
 for(const bad of [{route:"wrong-model"},{missingUsage:true},{missingModel:true},{wrongId:true},{tool:true}])await assert.rejects(collect(response(bad)));
});
test("default actual entry has no adapters and cannot enable provider",async()=>{
 const f=createQuickChatHandler({env,fetcher});assert.deepEqual(await (await f(request("capability"))).json(),{version:1,enabled:false,billingReady:false,streamReady:false,modelIds:[]});assert.equal((await f(request())).status,503);
});
test("one wallet reservation/dispatch; exact real-time SSE and wallet receipt; no replay",async()=>{
 const f=fixture();assert.deepEqual((await (await f.handler(request("capability"))).json()).modelIds,[modelId]);
 assert.equal((await f.handler(request("ask",{messages:[]}))).status,400);
 const r=await f.handler(request());assert.equal(r.status,200);assert.equal(r.headers.get("cache-control"),"private, no-store");const text=await r.text();assert.match(text,/event: delta/);assert.match(text,/Син/);assert.match(text,/тетика/);assert.match(text,new RegExp(receiptId));assert.equal(text.includes("provider-fixture-1"),false);
 assert.equal((await f.handler(request())).status,409);assert.equal(f.counts().opens,1);assert.equal(f.counts().settles,1);assert.equal(f.counts().unknown,0);
});
test("insufficient funds prevent dispatch; missing provider usage or unsettled receipt never signal done",async()=>{
 const f=fixture({balance:false});assert.equal((await f.handler(request())).status,402);assert.equal(f.counts().opens,0);
 for(const x of [fixture({streamOptions:{missingUsage:true}}),fixture({settle:false})]){
  const r=await x.handler(request()),s=await r.text();assert.match(s,/event: error/);assert.equal(s.includes("event: done"),false);assert.equal(x.counts().opens,1);assert.equal(x.counts().unknown,1);
 }
});
test("session revocation hides deltas but settles exact hold; disconnect does not duplicate provider",async()=>{
 const f=fixture({revoked:true});const s=await (await f.handler(request())).text();assert.equal(s.includes("event: delta"),false);assert.equal(s.includes("event: done"),false);assert.equal(f.counts().settles,1);
 const g=fixture(),r=await g.handler(request());await r.body.cancel();await Promise.all(g.pending);assert.equal(g.counts().opens,1);assert.equal(g.counts().settles,1);assert.equal((await g.handler(request())).status,409);
});
