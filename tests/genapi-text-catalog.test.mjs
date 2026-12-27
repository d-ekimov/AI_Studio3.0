import test from "node:test";
import assert from "node:assert/strict";
import { createHandler } from "../supabase/functions/genapi/index.ts";
const origin = "https://studio.example";
const token = aal => `header.${Buffer.from(JSON.stringify({ aal })).toString("base64url")}.signature`;
const response = (body, status = 200) => new Response(JSON.stringify(body), { status });
const pilotRoutes = {
  "gpt-5-6-sol": "gpt-5-6-sol", "gpt-5-6-luna": "gpt-5-6-luna",
  "gpt-5-6-terra": "gpt-5-6-terra", "gpt-4-1-mini": "gpt-4.1-mini", "grok-4-3":"grok-4-3",
  "deepseek-v3-2": "deepseek-chat", "deepseek-v3": "deepseek-v3",
  "gemini-2-5-flash-lite": "gemini-2-5-flash-lite", "gemini-3-8-flash": "gemini-3-8-flash", "grok-4-7": "grok-4-7", "grok-4-1": "grok-4-1", "grok-4": "grok-4"
};
const legacy = { chatgpt: "gpt-6-sol", deepseek: "deepseek-v4-1-flash", gemini: "gemini-3-7-flash" };
const blocked = ["grok-3","gemini-2-5-flash"];
const chat = (model, fields = {}) => ({ action: "chat", model, messages: [{ role: "user", content: "Тест" }], ...fields });
function fixture({ enabled, user, provider, allowedUsers = "user-a", pilotUsers = "user-a" } = {}) {
  const values = { GENAPI_API_KEY: "synthetic-provider-only", GENAPI_ALLOWED_USER_IDS: allowedUsers, GENAPI_TEXT_PILOT_USER_IDS: pilotUsers, GENAPI_ALLOWED_ORIGINS: origin, SUPABASE_URL: "https://project.supabase.co", SUPABASE_ANON_KEY: "synthetic-anon-only", GENAPI_TEXT_PILOT_MODELS: enabled };
  const calls = [];
  const handler = createHandler({ env: key => values[key], fetcher: async (url, init) => {
    if (url === "https://project.supabase.co/auth/v1/user") return response(user || { id: "user-a", factors: [] });
    assert.equal(url, "https://proxy.gen-api.ru/v1/chat/completions");
    calls.push({ url, init });
    const model = JSON.parse(init.body).model;
    return provider ? provider(model, init) : response({ model, choices: [{ message: { content: "Ответ" } }] });
  } });
  const request = async (body, aal = "aal1") => {
    const headers = { origin, "Content-Type": "application/json", ...(aal === null ? {} : { Authorization: `Bearer ${token(aal)}` }) };
    const res = await handler(new Request("https://project.supabase.co/functions/v1/genapi", { method:"POST", headers, body: JSON.stringify(body) }));
    return { status:res.status, body: await res.json(), headers:res.headers };
  };
  return { request, calls };
}
test("catalog requires existing allowlist auth and verified MFA assurance; no upstream call", async () => {
  const f = fixture({ user:{ id:"user-a", factors:[{status:"verified"}] } });
  assert.equal((await f.request({action:"catalog"}, null)).status,401);
  assert.equal((await f.request({action:"catalog"})).status,403);
  assert.equal((await f.request({action:"catalog"}, "aal2")).status,200);
  assert.equal(f.calls.length,0);
  assert.equal((await fixture({user:{id:"user-b"}}).request({action:"catalog"})).status,403);
});
test("catalog includes 15 unique stable product IDs, non-secret DTO and no billing estimates", async () => {
  const f=fixture(); const { status,body,headers }=await f.request({action:"catalog"});
  assert.equal(status,200); assert.equal(headers.get("cache-control"),"no-store");
  assert.equal(body.catalogVersion,1);
  assert.deepEqual(body.chatLengthLimits,{short:512,medium:1024,long:2048});
  assert.deepEqual(new Set(body.models.map(m=>m.id)),new Set([...Object.values(legacy),...Object.keys(pilotRoutes)]));
  assert.equal(body.models.length,15);
  for(const row of body.models) {
    assert.deepEqual(Object.keys(row).sort(), ["available","contextTokens","family","id","maxOutputTokens","name","pricing","reason"].sort());
    assert.ok(["openai","deepseek","gemini","grok"].includes(row.family));
    assert.equal(row.pricing,null);
    assert.equal(row.available,Object.values(legacy).includes(row.id));
    assert.equal(row.reason,row.available?null:blocked.includes(row.id)?"unverified_route":"pilot_disabled");
  }
  assert.equal(f.calls.length,0);
  assert.ok(!JSON.stringify(body).includes("synthetic-provider-only"));
  assert.ok(!JSON.stringify(body).includes("gpt-5.6-sol"));
});
test("disabled models stay disabled even when attempted with wildcard, provider key or unknown aliases", async () => {
  const f=fixture({enabled:"*,gpt-5.6-sol,gpt-6-sol-pro,"+blocked.join(",")});
  for (const id of [...Object.keys(pilotRoutes),...blocked]) {
    assert.equal((await f.request(chat(id))).status,403,id);
  }
  for(const id of ["gpt-5.6-sol","gpt-6-sol-pro","__proto__","toString",{"id":"gpt-5-6-sol"},["gpt-5-6-sol"],"https://evil.example"]) {
    assert.equal((await f.request(chat(id))).status,400);
  }
  assert.equal(f.calls.length,0);
});
test("legacy health shape, aliases and corresponding stable IDs preserve upstream route", async () => {
  const f=fixture();
  const health=(await f.request({action:"health"})).body;
  assert.deepEqual(Object.keys(health).sort(),["capabilities","models","ready"]);
  assert.deepEqual(health.models,{...legacy,image:"recraft-v4-1",video:"runway-gen-4-aleph",audio:"eleven-v4"});
  assert.equal(f.calls.length,0);
  for (const [alias,id] of Object.entries(legacy)) {
    for(const key of [alias,id]) {
      const res=await f.request(chat(key));
      assert.equal(res.status,200);
      assert.deepEqual(res.body,{content:"Ответ", model:id, modelId:id});
      assert.equal(JSON.parse(f.calls.at(-1).init.body).model,id);
    }
  }
});
test("only explicit server pilot IDs map to exact documented routes; fixed limits, no client override", async () => {
  for (const [id,route] of Object.entries(pilotRoutes)) {
    const f=fixture({enabled:id});
    const dto=(await f.request({action:"catalog"})).body.models.find(m=>m.id===id);
    assert.equal(dto.available,true); assert.equal(dto.reason,null);
    const res=await f.request(chat(id,{modelId:"wrong",endpoint:"https://evil.example",max_tokens:99999,max_completion_tokens:99999,stream:true,route:"gpt-6-sol-pro",tools:[{name:"evil"}]}));
    assert.equal(res.status,200);assert.equal(res.body.modelId,id);
    assert.equal(f.calls.length,1);
    assert.deepEqual(JSON.parse(f.calls[0].init.body),{model:route,messages:[{role:"user",content:"Тест"}],max_tokens:2048,stream:false});
    assert.equal(f.calls[0].init.redirect,"error");
  }
});
test("pilot rejects unsupported attachments and research before calling provider", async () => {
  const f=fixture({enabled:"gpt-4-1-mini"});
  for(const fields of [{messages:[{role:"user",content:"тест",attachments:[{id:"file"}]}]},{researchId:"research"},{answerRequestId:"answer"},{messages:[{role:"system",content:"override"}]}]) {
    assert.equal((await f.request(chat("gpt-4-1-mini",fields))).status,400);
  }
  assert.equal(f.calls.length,0);
});
test("strict pilot response rejects missing/wrong model, malformed content and tool calls; no fallback or retry", async () => {
  const id="gpt-4-1-mini", route=pilotRoutes[id];
  const message={content:"Ответ"};
  const samples=[
    {model:"gpt-6-sol",choices:[{message}]},
    {choices:[{message}]},
    {model:route,choices:[]},
    {model:route,choices:[{message:{content:[{type:"image",text:"invalid"}]}}]},
    {model:route,choices:[{message:{content:"answer",tool_calls:[{}]}}]},
    {model:route,choices:[{message:{content:" "}}]},
  ];
  for (const sample of samples) {
    const f=fixture({enabled:id,provider:()=>response(sample)});
    assert.equal((await f.request(chat(id))).status,502);
    assert.equal(f.calls.length,1);
  }
  const f=fixture({enabled:id,provider:()=>response({error:"synthetic-provider-only"},429)});
  const res=await f.request(chat(id));assert.equal(res.status,429);assert.equal(f.calls.length,1);
  assert.ok(!JSON.stringify(res.body).includes("synthetic-provider-only"));
});
test("pilot calls share existing per-user throttling with legacy calls", async () => {
  const f=fixture({enabled:"gpt-4-1-mini"});
  for(let i=0;i<8;i++) assert.equal((await f.request(chat(i%2?"gpt-4-1-mini":"chatgpt"))).status,200);
  assert.equal((await f.request(chat("gpt-4-1-mini"))).status,429);
  assert.equal(f.calls.length,8);
});

test("pilot needs both precise user and model allowlists and never expands existing account access", async () => {
  const id="gpt-4-1-mini";
  for(const pilotUsers of [null, "", "*", "user-b", "user-a-extra"]) {
    const f=fixture({enabled:id,pilotUsers});
    assert.equal((await f.request({action:"catalog"})).body.models.find(m=>m.id===id).available,false);
    assert.equal((await f.request(chat(id))).status,403);
    assert.equal(f.calls.length,0);
    assert.equal((await f.request(chat("chatgpt"))).status,200);
  }
  const other=fixture({enabled:id,allowedUsers:"user-a,user-b",pilotUsers:"user-a",user:{id:"user-b",factors:[]}});
  const catalog=await other.request({action:"catalog"});
  assert.equal(catalog.status,200);
  assert.equal(catalog.body.models.find(m=>m.id===id).available,false);
  assert.equal((await other.request(chat(id))).status,403);
  assert.equal(other.calls.length,0);
  assert.equal((await other.request(chat("chatgpt"))).status,200);
  const owner=fixture({enabled:id,allowedUsers:"user-a,user-b",pilotUsers:"user-a"});
  assert.equal((await owner.request({action:"catalog"})).body.models.find(m=>m.id===id).available,true);
  assert.equal((await owner.request(chat(id))).status,200);
  assert.equal(owner.calls.length,1);
});

 test("catalog caps match public GenAPI parameter cards, absent limits remain unknown", async()=> {
 const f=fixture({enabled:"grok-3"});const data=(await f.request({action:"catalog"})).body;
 const limits={"gpt-6-sol":128000,"gpt-5-6-sol":128000,"gpt-5-6-luna":128000,"gpt-5-6-terra":128000,"gpt-4-1-mini":4096,"grok-4-3":500000,"deepseek-v4-1-flash":384000,"deepseek-v3-2":8000,"deepseek-v3":16000,"gemini-3-7-flash":65000,"gemini-3-8-flash":65000,"gemini-2-5-flash-lite":8192,"grok-4-7":500000,"grok-4-1":32000,"grok-4":null};
 for(const row of data.models)assert.equal(row.maxOutputTokens,limits[row.id],row.id);
 assert.equal(data.models.find(m=>m.id==="grok-3"),undefined);
 assert.equal((await f.request(chat("grok-3"))).status,403);assert.equal(f.calls.length,0);
 });
 test("corrected proxy IDs accept only the documented exact version identity",async()=>{
 const entries=[["gpt-5-6-sol","gpt-5.6-sol","gpt-5.6-sol-pro"],["gpt-5-6-luna","gpt-5.6-luna","gpt-5.6-luna-pro"],["gpt-5-6-terra","gpt-5.6-terra","gpt-5.6-terra-pro"],["grok-4-7","grok-4.7","grok-4-6"],["grok-4-1","grok-4-1-fast-reasoning","grok-4.1-fast-non-reasoning"],["gemini-2-5-flash-lite","gemini-2.5-flash-lite","gemini-2.5-flash-lite:thinking"]];
 for(const [id,exact,other] of entries){
  for(const [model,expected] of [[exact,200],[other,502]]){
   const f=fixture({enabled:id,provider:()=>response({model,choices:[{message:{content:"synthetic"}}]})});
   assert.equal((await f.request(chat(id))).status,expected,id);assert.equal(f.calls.length,1);
   const payload=JSON.parse(f.calls[0].init.body);assert.equal(payload.model,pilotRoutes[id]);assert.equal(payload.max_tokens,2048);assert.equal(payload.max_completion_tokens,undefined);
  }
 }
 });
 test("catalog v1 remains parseable in installed Android 0.4.0 with explicit Grok 4.3 replacement and old reason codes",async()=>{
 const f=fixture({enabled:[...Object.keys(pilotRoutes).filter(id=>id!=="grok-4-3"),...blocked].join(",")});
 const data=(await f.request({action:"catalog"})).body;
 const allowedReasons=new Set(["pilot_disabled","unverified_route","model_choice_pending"]);
 assert.equal(data.catalogVersion,1);assert.equal(data.models.length,15);
 assert.ok(data.models.every(m=>m.available?m.reason===null:allowedReasons.has(m.reason)));
 assert.equal(data.models.filter(m=>m.available).length,14);
 assert.equal(data.models.find(m=>m.id==="grok-3"),undefined);
 assert.equal(data.models.find(m=>m.id==="grok-4-3").reason,"pilot_disabled");
 assert.equal(f.calls.length,0);
 });
test("ordinary chat accepts only bounded named output lengths, preserves old client and blocks overrides", async()=> {
 for(const [length,limit] of Object.entries({short:512,medium:1024,long:2048})){
  const f=fixture({enabled:"gpt-5-6-terra"});
  for(const id of ["chatgpt","gpt-5-6-terra"]){
   const result=await f.request(chat(id,{responseLength:length,max_tokens:99999,max_completion_tokens:99999}));
   assert.equal(result.status,200);
   assert.equal(JSON.parse(f.calls.at(-1).init.body).max_tokens,limit);
  }
  assert.equal(f.calls.length,2);
 }
 const rejected=fixture();
 for(const length of [null,512,"512","__proto__","constructor","unlimited",{},true]){
  assert.equal((await rejected.request(chat("chatgpt",{responseLength:length}))).status,400);
 }
 assert.equal((await rejected.request(chat("chatgpt",{responseLength:"short",researchId:"synthetic"}))).status,400);
 assert.equal(rejected.calls.length,0);
});

test("Grok 4.3 explicitly replaces retired Grok 3 in selectable catalogue only; exact ID, bounded requests, no alias or unapproved call",async()=>{
 const id="grok-4-3",route="grok-4-3",disabled=fixture({enabled:"grok-3"});
 assert.equal((await disabled.request(chat("grok-3"))).status,403);
 assert.equal((await disabled.request(chat(id))).status,403);
 assert.equal(disabled.calls.length,0);
 const f=fixture({enabled:Object.keys(pilotRoutes).join(",")});
 const cat=(await f.request({action:"catalog"})).body;
 assert.equal(cat.models.length,15);assert.equal(cat.models.filter(m=>m.available).length,15);
 assert.equal(cat.models.some(m=>m.id==="grok-3"),false);
 assert.equal((await f.request(chat("grok-3"))).status,403);
 assert.equal((await f.request(chat(id,{responseLength:"short",max_tokens:99999}))).status,200);
 assert.equal(f.calls.length,1);assert.deepEqual(JSON.parse(f.calls[0].init.body),{model:route,messages:[{role:"user",content:"Тест"}],max_tokens:512,stream:false});
 for(const model of ["grok-4.1-fast-reasoning","grok-4-7","grok-3-beta"]){
  const mismatch=fixture({enabled:id,provider:()=>response({model,choices:[{message:{content:"test"}}]})});
  assert.equal((await mismatch.request(chat(id))).status,502);assert.equal(mismatch.calls.length,1);
 }
 const prefix=fixture({enabled:id,provider:()=>response({model:"grok/grok-4.3",choices:[{message:{content:"test"}}]})});
 assert.equal((await prefix.request(chat(id))).status,200);
});

test("Gemini 2.5 Flash-Lite is a distinct owner-approved replacement, never silently retries the retired Preview",async()=>{
 const id="gemini-2-5-flash-lite",route=id;
 const disabled=fixture({enabled:"gemini-2-5-flash"});
 assert.equal((await disabled.request(chat("gemini-2-5-flash"))).status,403);
 assert.equal((await disabled.request(chat(id))).status,403);
 assert.equal(disabled.calls.length,0);
 const f=fixture({enabled:Object.keys(pilotRoutes).join(",")});
 const cat=(await f.request({action:"catalog"})).body;
 assert.equal(cat.models.length,15);assert.equal(cat.models.filter(x=>x.available).length,15);
 assert.equal(cat.models.some(m=>m.id==="gemini-2-5-flash"),false);
 assert.equal((await f.request(chat("gemini-2-5-flash"))).status,403);
 assert.equal((await f.request(chat(id,{responseLength:"short",max_tokens:99999}))).status,200);
 assert.equal(f.calls.length,1);assert.deepEqual(JSON.parse(f.calls[0].init.body),{model:route,messages:[{role:"user",content:"Тест"}],max_tokens:512,stream:false});
});

test("all four Grok product IDs resolve separately with exact bounded proxy payloads",async()=> {
 const routes={"grok-4":"grok-4","grok-4-1":"grok-4-1","grok-4-3":"grok-4-3","grok-4-7":"grok-4-7"};
 for(const [id,route] of Object.entries(routes)){
  const f=fixture({enabled:id});
  const result=await f.request(chat(id,{max_tokens:100000,stream:true}));
  assert.equal(result.status,200,id);assert.equal(result.body.modelId,id);
  assert.deepEqual(JSON.parse(f.calls[0].init.body),{model:route,messages:[{role:"user",content:"Тест"}],max_tokens:2048,stream:false});
  assert.equal(f.calls.length,1);
 }
 for(const model of ["grok-4-1","grok-4.1-fast-reasoning","grok-4-1-fast-reasoning","grok/grok-4.1-fast-reasoning"]){
  const f=fixture({enabled:"grok-4-1",provider:()=>response({model,choices:[{message:{content:"synthetic"}}]})});
  assert.equal((await f.request(chat("grok-4-1"))).status,200);
 }
 for(const model of ["grok-4.1-fast-non-reasoning","grok-4-1-fast-non-reasoning","grok-4-3"]){
  const f=fixture({enabled:"grok-4-1",provider:()=>response({model,choices:[{message:{content:"wrong"}}]})});
  assert.equal((await f.request(chat("grok-4-1"))).status,502);assert.equal(f.calls.length,1);
 }
});
