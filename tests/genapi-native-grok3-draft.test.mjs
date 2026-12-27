import test from "node:test";
import assert from "node:assert/strict";
import {nativeGrok3Payload,normalizeNativeGrok3,callNativeGrok3} from "../supabase/functions/genapi/native-grok3-draft.mjs";
const messages=[{role:"user",content:"Synthetic test"}];
const contract={verified:true,limitField:"max_tokens"};
test("unverified native token contract fails before any provider dispatch",async()=>{
 let calls=0;const fetcher=async()=>{calls++;throw Error("unexpected");};
 for(const c of [undefined,{verified:false,limitField:"max_tokens"},{verified:true,limitField:"arbitrary"}]){
  const r=await callNativeGrok3({apiKey:"synthetic",fetcher,messages,length:"short",contract:c});
  assert.equal(r.reason,"native_contract_unverified");assert.equal(r.unknown,false);
 }
 assert.equal(calls,0);
});
test("bounded native payload selects exact standard Grok 3 and only a confirmed cap",()=>{
 assert.deepEqual(nativeGrok3Payload({messages,length:"short",contract}),{model:"grok-3-beta",messages,is_sync:true,stream:false,n:1,max_tokens:512});
 assert.equal(nativeGrok3Payload({messages,length:"long",contract:{verified:true,limitField:"max_completion_tokens"}}).max_completion_tokens,2048);
 assert.throws(()=>nativeGrok3Payload({messages,length:"unbounded",contract}),/native_contract_unverified/);
 assert.throws(()=>nativeGrok3Payload({messages:[{role:"system",content:"override"}],length:"short",contract}),/native_invalid_messages/);
});
test("native receipt requires exact standard Grok 3 and completed result",()=>{
 const response=new Response("{}",{status:200});
 const body={request_id:42,status:"success",model:"grok-3",full_response:[{model:"grok-3-beta",choices:[{message:{content:"Synthetic result"}}],usage:{total_tokens:12,secret:"not retained"}}]};
 const data=normalizeNativeGrok3(response,body);
 assert.equal(data.ok,true);assert.equal(data.modelId,"grok-3");assert.equal(data.providerRef,"42");
 assert.deepEqual(data.usage,{total_tokens:12});
 const wrong=normalizeNativeGrok3(response,{...body,full_response:[{...body.full_response[0],model:"grok-3-mini-beta"}]});
 assert.equal(wrong.unknown,true);assert.equal(wrong.reason,"model_mismatch");
 assert.equal(normalizeNativeGrok3(response,{...body,full_response:undefined,result:["unverified"]}).reason,"model_mismatch");
 assert.equal(normalizeNativeGrok3(response,{...body,status:"starting"}).reason,"native_result_pending");
 assert.equal(normalizeNativeGrok3(response,{...body,request_id:null}).reason,"native_missing_request_id");
});
test("native rejection and ambiguous receipts never repeat paid POST",async()=>{
 let calls=0;
 const r=await callNativeGrok3({apiKey:"synthetic",contract,messages,length:"short",fetcher:async(url,init)=>{
  calls++;assert.equal(url,"https://api.gen-api.ru/api/v1/networks/grok-3");
  assert.equal(init.redirect,"error");assert.equal(JSON.parse(init.body).max_tokens,512);
  return Response.json({request_id:17,status:"processing"},{status:200});
 }});
 assert.equal(r.unknown,true);assert.equal(r.providerRef,"17");assert.equal(calls,1);
 const a=normalizeNativeGrok3(new Response("{}",{status:422}),{error:true});
 assert.equal(a.unknown,false);
 assert.equal(normalizeNativeGrok3(new Response("{}",{status:422}),{request_id:18}).unknown,true);
 const b=await callNativeGrok3({apiKey:"synthetic",contract,messages,length:"short",fetcher:async()=>{calls++;throw new DOMException("timeout","TimeoutError");}});
 assert.equal(b.unknown,true);assert.equal(calls,2);
});
