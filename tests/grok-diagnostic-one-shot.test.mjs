import test from "node:test";
import assert from "node:assert/strict";
import {createDiagnostic} from "../supabase/functions/ai-studio-grok-check-20261227/diagnostic.mjs";
const now=()=>Date.parse("2026-12-27T19:35:00Z");
const admin="sb_secret_synthetic_admin_only",provider="synthetic_genapi";
const env=k=>({SUPABASE_URL:"https://zzjfceazpjpavnyyigek.supabase.co",SUPABASE_SECRET_KEYS:JSON.stringify({default:admin}),GENAPI_API_KEY:provider})[k];
const run="grok46-check-20261227-2239";
const send=(handler,key=admin,body={run})=>handler(new Request("https://example.test/diagnostic",{method:"POST",headers:{apikey:key,"Content-Type":"application/json"},body:JSON.stringify(body)}));
test("unauthorized, expired, wrong body fail closed before any network",async()=>{
 let calls=0;const fetcher=async()=>{calls++;throw Error("unexpected");};
 const h=createDiagnostic({env,fetcher,now});
 assert.equal((await send(h,"sb_publishable_fake")).status,403);
 assert.equal((await send(h,admin,{run,model:"arbitrary"})).status,400);
 assert.equal((await send(createDiagnostic({env,fetcher,now:()=>Date.parse("2026-12-27T20:21:00Z")}))).status,410);
 assert.equal(calls,0);
});
test("budget check refuses before claim or paid generation",async()=>{
 let calls=0;
 const h=createDiagnostic({env,now,fetcher:async(url)=>{calls++;assert.equal(url,"https://api.gen-api.ru/api/v1/user");return Response.json({balance:1.99});}});
 assert.equal((await send(h)).status,402);assert.equal(calls,1);
});
test("one durable claim, exactly one bounded request, with visible text and cap reporting",async()=>{
 let claimed=false,charge=0,saved=null;const paid=[];
 const h=createDiagnostic({env,now,fetcher:async(url,init)=>{
  if(url==="https://api.gen-api.ru/api/v1/user"){
   assert.equal(init.headers.Authorization,"Bearer "+provider);
   return Response.json({balance:20-charge,private:"not returned"});
  }
  if(url.includes("/rest/v1/ai_studio_grok46_check_20261227")){
   assert.equal(init.headers.apikey,admin);
   if(init.method==="POST"){if(claimed)return new Response("",{status:409});claimed=true;assert.deepEqual(JSON.parse(init.body),{id:run});return new Response("",{status:201});}
   if(init.method==="PATCH"){saved=JSON.parse(init.body);return new Response(null,{status:204});}
  }
  assert.equal(url,"https://proxy.gen-api.ru/v1/chat/completions");assert.equal(init.redirect,"error");
  assert.equal(init.headers.Authorization,"Bearer "+provider);
  const input=JSON.parse(init.body);
  assert.deepEqual(input,{model:input.model,messages:[{role:"user",content:"Reply exactly OK."}],max_tokens:100,stream:false});
  paid.push(input.model);
  charge+=0.1;
  return Response.json({id:"synthetic-"+input.model,model:input.model,choices:[{message:{content:"OK"},finish_reason:"stop"}],usage:{prompt_tokens:8,completion_tokens:106,total_tokens:114,completion_tokens_details:{reasoning_tokens:104}}});
 }});
 const res=await Promise.all([send(h),send(h)]);
 assert.deepEqual(res.map(x=>x.status).sort(),[200,409]);
 assert.deepEqual(paid,["grok-4-6"]);
 const body=await res.find(x=>x.status===200).json();
 assert.equal(body.results.length,1);assert.equal(body.results[0].status,"cap_exceeded");assert.equal(body.results[0].hasText,true);assert.equal(body.results[0].reasoningTokens,104);
 assert.equal(body.observedBalanceDelta,0.1);assert.equal(body.saved,true);
 assert.equal(saved.results.results.length,1);
 assert.ok(!JSON.stringify(body).includes(provider));assert.ok(!JSON.stringify(body).includes(admin));assert.ok(!JSON.stringify(body).includes("private error"));
 assert.equal((await send(h)).status,409);assert.equal(paid.length,1);
});
