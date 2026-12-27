import test from "node:test";
import assert from "node:assert/strict";
import {tokenReceipt,tavilyReceipt,answerUsage} from "../supabase/functions/research/usage-receipts.mjs";
import {researchStep} from "../supabase/functions/research/index.ts";
import {groundedChat} from "../supabase/functions/_shared/grounded-chat.mjs";
const jobId="22222222-2222-4222-8222-222222222222",userId="11111111-1111-4111-8111-111111111111";
const env=name=>({GENAPI_API_KEY:"fake-key",TAVILY_API_KEY:"fake-tavily",SUPABASE_URL:"https://project.supabase.co",SUPABASE_SERVICE_ROLE_KEY:"fake-role"})[name];
const json=(data,status=200)=>new Response(JSON.stringify(data),{status,headers:{"Content-Type":"application/json"}});
const content="Verified documentation has a sufficiently long excerpt explaining the current memory allowance and its limits.";
const source={id:"source-id",label:"S1",url:"https://example.com/doc",title:"Documentation",status:"extracted",content};
const plan={id:jobId,user_id:userId,mode:"deep",phase:"plan",query:"Verify current documentation",work:{},status:"running"};
const search={...plan,mode:"web",phase:"search",work:{queries:["one"],searchIndex:0,urls:[],failed:[],extractIndex:0}};
const extract={...search,phase:"extract",work:{...search.work,urls:[{url:source.url,title:source.title}]}};
const analyse={...plan,phase:"analyse",work:{queries:["one"],urls:[{url:source.url,title:source.title}]}};
function fixture(job, options={}){
 const row=structuredClone(job),calls=[],writes=[],finishes=[],patches=[],order=[];
 const store={
  async rpc(name,args){
   if(name==="research_begin_call"){order.push("begin");calls.push(args);return "call-id";}
   if(name==="research_finish_step"){order.push("finish");finishes.push(args);row.work=args.p_work;row.phase=args.p_phase;return;}
   throw Error(name);
  },
  async rest(path,method,body){
   writes.push({path,method,body});
   if(Object.hasOwn(body,"usage")){order.push("usage");if(options.writeFailed)throw Error("Storage unavailable");return options.noRow?[]:[{id:"call-id"}];}
   return [{id:"call-id"}];
  },
  sources:async()=>options.sources??[source],job:async()=>options.cancelled?{...row,status:"cancelled"}:row,
  patch:async(id,body)=>{patches.push({id,body});Object.assign(row,body);}
 };
 return {row,store,calls,writes,finishes,patches,order};
}
test("token evidence is minimal and never inferred from text or synthesized",()=>{
 const raw={prompt_tokens:100,completion_tokens:20,total_tokens:120,raw:"PRIVATE",details:{token:"PRIVATE"}};
 const r=tokenReceipt("deepseek-v4-1-flash","plan",raw);
 assert.deepEqual(r,{version:1,provider:"genapi",model:"deepseek-v4-1-flash",stage:"plan",unit:"tokens",status:"reported",reconciliation_required:false,tokens:{prompt_tokens:100,completion_tokens:20,total_tokens:120}});
 const partial=tokenReceipt("deepseek-v4-1-flash","analyse",{prompt_tokens:100});
 assert.equal(partial.status,"unknown");assert.equal(partial.reconciliation_required,true);assert.deepEqual(partial.tokens,{prompt_tokens:100});
 for(const usage of [null,undefined,{},[],{prompt_tokens:"10",completion_tokens:5},{prompt_tokens:-1,completion_tokens:5},{prompt_tokens:1.2,completion_tokens:5},{prompt_tokens:Infinity,completion_tokens:5},{prompt_tokens:1,completion_tokens:5,total_tokens:999},{prompt_tokens:1,completion_tokens:5,total_tokens:"6"},{prompt_tokens:1,completion_tokens:Number.MAX_SAFE_INTEGER+1}]){
  const receipt=tokenReceipt("deepseek-v4-1-flash","plan",usage);
  assert.equal(receipt.status,"unknown");assert.equal(receipt.reconciliation_required,true);
 }
 const noTotal=tokenReceipt("deepseek-v4-1-flash","analyse",{prompt_tokens:1,completion_tokens:0});
 assert.equal(noTotal.status,"reported");assert.deepEqual(noTotal.tokens,{prompt_tokens:1,completion_tokens:0});assert.ok(!("total_tokens" in noTotal.tokens));
 assert.deepEqual(answerUsage(null,null),{answer:null,verification:null,receipts:{answer:null,verification:null}});
});
test("Tavily preserves reported zero, fractional and over-reserve credits; malformed usage remains unknown",()=>{
 for(const value of [0,0.2,1,3]){
  const r=tavilyReceipt("extract:0",1,{credits:value,secret:"PRIVATE"});
  assert.equal(r.status,"reported");assert.equal(r.reported_credits,value);assert.equal(r.accounting_credits,value);
  assert.equal(r.reconciliation_required,value>1);assert.equal(r.accounting_basis,"reported");
  assert.doesNotMatch(JSON.stringify(r),/PRIVATE/);
 }
 for(const usage of [null,undefined,{},[],{credits:"1"},{credits:null},{credits:-1},{credits:NaN},{credits:Infinity},{credits:Number.MAX_SAFE_INTEGER+1}]){
  const r=tavilyReceipt("search:0",2,usage);
  assert.equal(r.status,"unknown");assert.equal(r.reported_credits,null);assert.equal(r.accounting_credits,2);assert.equal(r.accounting_basis,"reservation_fallback");assert.equal(r.reconciliation_required,true);
 }
});
test("both DeepSeek stages record actual tokens before existing phase finish without consuming search credits",async()=>{
 for(const [job,expected,payload,cap] of [[plan,"search",'{"queries":["primary"]}',2500],[analyse,"ready","Evidence S1.",4096]]){
  const f=fixture(job);let paid=0;
  await researchStep(f.row,{env,store:f.store,fetcher:async(url,init)=>{
   paid++;f.order.push("provider");assert.equal(url,"https://proxy.gen-api.ru/v1/chat/completions");
   const body=JSON.parse(init.body);assert.equal(body.model,"deepseek-v4-1-flash");assert.equal(body.max_tokens,cap);assert.equal(body.reasoning_effort,"none");
   return json({choices:[{message:{content:payload}}],usage:{prompt_tokens:101,completion_tokens:29,total_tokens:130,raw:"PRIVATE"}});
  }});
  assert.equal(paid,1);assert.deepEqual(f.order,["begin","provider","usage","finish"]);
  assert.equal(f.row.phase,expected);assert.equal(f.calls[0].p_step,job.phase);assert.equal(f.calls[0].p_credits,0);
  assert.equal(f.finishes[0].p_actual,null);assert.match(f.writes[0].path,/job_id=eq\./);assert.match(f.writes[0].path,/usage=is.null/);
  const receipt=f.writes[0].body.usage;
  assert.equal(receipt.stage,job.phase);assert.equal(receipt.model,"deepseek-v4-1-flash");assert.equal(receipt.status,"reported");
  assert.deepEqual(receipt.tokens,{prompt_tokens:101,completion_tokens:29,total_tokens:130});assert.doesNotMatch(JSON.stringify(receipt),/PRIVATE/);
 }
});
test("DeepSeek malformed or missing usage is not reconstructed and malformed content retains received evidence",async()=>{
 for(const [usage,payload,expected] of [[undefined,'{"queries":["one"]}',"queued"],[{prompt_tokens:7,completion_tokens:9,total_tokens:16},"not valid JSON","unknown"]]){
  const f=fixture(plan);let calls=0;
  await researchStep(f.row,{env,store:f.store,fetcher:async()=>{calls++;return json({usage,choices:[{message:{content:payload}}]});}});
  assert.equal(calls,1);
  const saved=f.writes.filter(w=>Object.hasOwn(w.body,"usage"));
  assert.equal(saved.length,1);
  if(expected==="queued"){assert.equal(f.finishes.length,1);assert.equal(saved[0].body.usage.status,"unknown");assert.deepEqual(saved[0].body.usage.tokens,{});}
  else{assert.equal(f.patches[0].body.status,"unknown");assert.equal(saved[0].body.usage.status,"reported");assert.deepEqual(saved[0].body.usage.tokens,{prompt_tokens:7,completion_tokens:9,total_tokens:16});}
 }
});
test("Tavily search/extract use include_usage and retain reservation-accounting fallback separately",async()=>{
 for(const job of [search,extract]){
  for(const usage of [undefined,{credits:0},{credits:0.2},{credits:-1},{credits:3}]){
   const f=fixture(job);let paid=0;
   await researchStep(f.row,{env,store:f.store,fetcher:async(url,init)=>{
    paid++;f.order.push("provider");assert.equal(JSON.parse(init.body).include_usage,true);
    return json({results:[{url:source.url,title:source.title,raw_content:content}],usage});
   }});
   assert.equal(paid,1);assert.deepEqual(f.order,["begin","provider","usage","finish"]);
   const r=f.writes[0].body.usage;
   assert.equal(r.stage,job.phase+":0");assert.equal(r.unit,"credits");assert.equal(r.reserved_credits,1);
   const known=usage!==undefined&&usage.credits>=0;
   assert.equal(r.reported_credits,known?usage.credits:null);assert.equal(r.accounting_credits,known?usage.credits:1);
   assert.equal(r.reconciliation_required,!known||usage.credits>1);assert.equal(f.finishes[0].p_actual,r.accounting_credits);
   assert.equal(f.calls[0].p_credits,1);
  }
 }
});
test("unknown provider transport outcome leaves reconciliation marker and no paid retry",async()=>{
 for(const job of [plan,search]){
  const f=fixture(job);let calls=0;
  await researchStep(f.row,{env,store:f.store,fetcher:async()=>{calls++;throw new Error("sensitive-network-detail");}});
  assert.equal(calls,1);assert.equal(f.finishes.length,0);assert.equal(f.writes[0].body.usage.status,"unknown");
  assert.equal(f.writes[0].body.usage.reconciliation_required,true);assert.equal(f.patches[0].body.status,"unknown");
  assert.doesNotMatch(JSON.stringify(f.writes[0].body),/sensitive-network-detail/);assert.doesNotMatch(f.patches[0].body.error,/sensitive-network-detail/);
  assert.match(f.writes[1].path,/status=eq.requested/);
 }
});
test("ambiguous receipt write stops before phase progression and never resubmits provider",async()=>{
 for(const options of [{noRow:true},{writeFailed:true}]){
  const f=fixture(search,options);let calls=0;
  await researchStep(f.row,{env,store:f.store,fetcher:async()=>{calls++;return json({results:[{url:source.url}],usage:{credits:1}});}});
  assert.equal(calls,1);assert.equal(f.finishes.length,0);assert.equal(f.patches[0].body.status,"unknown");
  assert.equal(f.writes.filter(w=>Object.hasOwn(w.body,"usage")).length,1);
 }
});
test("empty extraction retains usage separately and cannot overwrite cancellation",async()=>{
 const f=fixture(extract,{sources:[],cancelled:true});
 await researchStep(f.row,{env,store:f.store,fetcher:async()=>json({results:[],failed_results:[{url:source.url}],usage:{credits:0}})});
 assert.equal(f.writes[0].body.usage.reported_credits,0);assert.equal(f.writes[1].body.actual,0);
 assert.match(f.writes[1].path,/status=eq.requested/);assert.match(f.writes[2].path,/status=eq.running/);
 assert.equal(f.patches.length,0);assert.equal(f.finishes.length,0);
});
function answerFixture(outcomes){
 const writes=[],paid=[],result={id:jobId,user_id:userId,status:"ready",mode:"web",query:"limits"};
 const fetcher=async(url,init)=>{
  if(url.includes("research_jobs?"))return json([result]);
  if(url.includes("rpc/research_answer_claim"))return json({id:"answer-id",status:"requested",claimed:true});
  if(url.includes("research_sources?"))return json([source]);
  if(url.includes("research_calls?")){writes.push({url,body:JSON.parse(init.body)});return json([{id:"answer-id"}]);}
  throw Error("Unexpected route");
 };
 const provider=async body=>{paid.push(body.model);const outcome=outcomes[paid.length-1];if(outcome instanceof Error)throw outcome;return outcome;};
 const call=()=>groundedChat({body:{model:"deepseek",researchId:jobId,answerRequestId:userId},user:{id:userId},env,fetcher,provider,messages:[{role:"user",content:"limits?"}]});
 return {writes,paid,call};
}
const draft={usage:{prompt_tokens:55,completion_tokens:20,total_tokens:75,raw:"PRIVATE"},choices:[{message:{content:JSON.stringify({sections:[{claims:[{text:"The documentation explains limits.",evidence:[{source_id:"S1",quote:"explaining the current memory allowance and its limits"}]}]}]})}}]};
test("answer and verification receipts preserve old keys while separating provider stages",async()=>{
 const f=answerFixture([draft,{usage:{prompt_tokens:60,completion_tokens:2},choices:[{message:{content:'{"supported":[true]}'}}]}]);
 const result=await f.call();assert.match(result.content,/documentation/);
 assert.deepEqual(f.paid,["deepseek-v4-1-flash","gemini-3-7-flash"]);
 const settled=f.writes.at(-1).body;assert.equal(settled.status,"succeeded");assert.deepEqual(settled.usage.answer,{prompt_tokens:55,completion_tokens:20,total_tokens:75});
 assert.deepEqual(settled.usage.verification,{prompt_tokens:60,completion_tokens:2});
 assert.equal(settled.usage.receipts.answer.stage,"answer");assert.equal(settled.usage.receipts.verification.stage,"verification");
 assert.equal(f.writes[1].body.usage.receipts.verification.status,"unknown");
 assert.doesNotMatch(JSON.stringify(settled.usage),/PRIVATE/);
});
test("verification failure retains successful draft tokens, unknown verification and no paid retry",async()=>{
 const f=answerFixture([draft,new Error("transport failure")]);
 await assert.rejects(f.call,/transport failure/);
 assert.equal(f.paid.length,2);
 const settled=f.writes.at(-1);assert.match(settled.url,/status=eq.requested/);assert.equal(settled.body.status,"unknown");
 assert.equal(settled.body.usage.receipts.answer.status,"reported");assert.equal(settled.body.usage.receipts.verification.status,"unknown");
 assert.deepEqual(settled.body.usage.answer,{prompt_tokens:55,completion_tokens:20,total_tokens:75});assert.equal(settled.body.usage.verification,null);
});
