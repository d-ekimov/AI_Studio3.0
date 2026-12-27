import test from "node:test";
import assert from "node:assert/strict";
import {createResearchDiagnostic} from "../supabase/functions/ai-studio-research-check-20261227/diagnostic.mjs";
const now=()=>Date.parse("2026-12-27T20:32:00Z");
const admin="sb_secret_synthetic_admin_only",key="synthetic_genapi",tavily="synthetic_tavily";
const env=k=>({SUPABASE_URL:"https://zzjfceazpjpavnyyigek.supabase.co",SUPABASE_SECRET_KEYS:JSON.stringify({default:admin}),GENAPI_API_KEY:key,TAVILY_API_KEY:tavily})[k];
const run="research-check-20261227-2331",send=(h,action="web",a=admin,body={run,action})=>h(new Request("https://fixture.invalid/check",{method:"POST",headers:{apikey:a,"Content-Type":"application/json"},body:JSON.stringify(body)}));
test("unauthorized, wrong body, expired fail closed",async()=>{
 let calls=0;const fetcher=async()=>{calls++;throw Error("unexpected")};const h=createResearchDiagnostic({env,fetcher,now});
 assert.equal((await send(h,"web","sb_publishable_fake")).status,403);
 assert.equal((await send(h,"web",admin,{run,action:"web",query:"arbitrary"})).status,400);
 assert.equal((await send(createResearchDiagnostic({env,fetcher,now:()=>Date.parse("2026-12-27T22:01:00Z")}))).status,410);assert.equal(calls,0);
});
test("low balance prevents any claim, Tavily or model POST",async()=>{
 let reads=0,balanceReads=0;const h=createResearchDiagnostic({env,now,fetcher:async(url,init)=>{assert.equal(init.method,"GET");if(url.startsWith("https://zzjfceazpjpavnyyigek.supabase.co/rest/v1/")){reads++;return Response.json([]);}assert.equal(url,"https://api.gen-api.ru/api/v1/user");balanceReads++;return Response.json({balance:14.99});}});
 assert.equal((await send(h)).status,402);assert.equal(reads,1);assert.equal(balanceReads,1);
});
test("exact web and deep flows, durable one-shot stages, budget and cited answers, no private payload",async()=>{
 const records=new Map(),paid=[],searches=[];let balance=100;
 const quote="UTF-8 is compatible with ASCII.";
 const content=quote+" Its encoding uses variable-length byte sequences to represent Unicode scalar values. This is synthetic fixture text.";
 const h=createResearchDiagnostic({env,now,fetcher:async(url,init)=>{
  const u=new URL(url),p=u.pathname;
  if(p.startsWith("/rest/v1/ai_studio_research_check_20261227")){
   assert.equal(init.headers.apikey,admin);const id=u.searchParams.get("id")?.slice(3);
   if(init.method==="GET")return Response.json(records.has(id)?[{id,record:records.get(id)}]:[]);
   const data=JSON.parse(init.body);
   if(init.method==="POST"){if(records.has(data.id))return new Response("",{status:409});records.set(data.id,data.record);return new Response("",{status:201});}
   if(init.method==="PATCH"){assert.ok(records.has(id));records.set(id,data.record);return Response.json([{id,record:data.record}]);}
  }
  if(url==="https://api.gen-api.ru/api/v1/user"){assert.equal(init.headers.Authorization,"Bearer "+key);return Response.json({balance});}
  if(url==="https://proxy.gen-api.ru/v1/chat/completions"){
   assert.equal(init.headers.Authorization,"Bearer "+key);assert.equal(init.method,"POST");
   const body=JSON.parse(init.body),system=body.messages[0].content;assert.ok(body.max_tokens<=4096);let answer;
   if(system.includes("Составь до четырёх"))answer=JSON.stringify({queries:["synthetic unicode"]});
   else if(system.includes("Сопоставь"))answer="Synthetic analysis of S1.";
   else if(system.includes("Проверь, обосновывает"))answer=JSON.stringify({supported:[true]});
   else answer=JSON.stringify({sections:[{heading:"Result",claims:[{text:"UTF-8 retains ASCII compatibility.",evidence:[{source_id:"S1",quote}]}]}],uncertainties:[]});
   balance-=.1;paid.push(body.model);
   return Response.json({model:body.model,choices:[{message:{content:answer},finish_reason:"stop"}],usage:{prompt_tokens:20,completion_tokens:16}});
  }
  assert.equal(u.hostname,"api.tavily.com");assert.equal(init.headers.Authorization,"Bearer "+tavily);
  const b=JSON.parse(init.body);assert.equal(b.include_usage,true);
  if(p==="/search"){searches.push(b.search_depth);return Response.json({results:[{url:"https://example.com/spec",title:"Synthetic primary",content:"Synthetic snippet"}],usage:{credits:b.search_depth==="advanced"?2:1}});}
  assert.equal(p,"/extract");assert.deepEqual(b.urls,["https://example.com/spec"]);return Response.json({results:[{url:b.urls[0],raw_content:content}],usage:{credits:1}});
 }});
 const res=await Promise.all([send(h),send(h)]);assert.deepEqual(res.map(x=>x.status).sort(),[200,409]);
 const web=await res.find(x=>x.status===200).json();assert.equal(web.status,"success");assert.equal(web.citationCount,1);assert.equal(web.creditTotal,2);
 const deep=await (await send(h,"deep")).json();assert.equal(deep.status,"success");assert.equal(deep.citationCount,1);assert.equal(deep.creditTotal,5);
 assert.equal(paid.length,6);assert.deepEqual(searches,["basic","advanced"]);assert.equal((await send(h,"deep")).status,409);assert.equal(paid.length,6);
 const status=await (await send(h,"status")).json();assert.equal(status.deep.status,"success");
 assert.ok(!JSON.stringify(status).includes("example.com"));assert.ok(!JSON.stringify(status).includes(quote));assert.ok(!JSON.stringify(status).includes(key));assert.ok(!JSON.stringify(status).includes(tavily));
});
