import {researchStep} from "./research/step.mjs";
import {groundedChat} from "./_shared/grounded-chat.mjs";
import {boundedJson} from "./research/core.mjs";
const RUN="research-check-20261227-2331",TABLE="ai_studio_research_check_20261227",PROJECT="https://zzjfceazpjpavnyyigek.supabase.co";
const DEADLINE=Date.parse("2026-12-27T22:00:00Z"),FAKE="https://synthetic.invalid",BUDGET=15,CREDITS=14;
const GEN="https://proxy.gen-api.ru/v1/chat/completions",BALANCE="https://api.gen-api.ru/api/v1/user",TAV="https://api.tavily.com/";
const QUERY="What is UTF-8 and its compatibility with ASCII according to primary Unicode or IETF sources?";
const enc=new TextEncoder(),json=(status,body)=>new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json","Cache-Control":"no-store"}});
function adminKey(env){try{const k=JSON.parse(env("SUPABASE_SECRET_KEYS")||"{}").default;return typeof k==="string"&&k.startsWith("sb_secret_")?k:null;}catch{return null;}}
async function equals(a,b){if(typeof a!=="string"||typeof b!=="string"||a.length>512||b.length<16||b.length>512)return false;const [x,y]=await Promise.all([a,b].map(v=>crypto.subtle.digest("SHA-256",enc.encode(v))));let d=0;const m=new Uint8Array(x),n=new Uint8Array(y);for(let i=0;i<32;i++)d|=m[i]^n[i];return d===0;}
const safeInt=v=>Number.isSafeInteger(v)&&v>=0&&v<10000000?v:null;
const cleanNumber=v=>typeof v==="number"&&Number.isFinite(v)&&v>=0?v:null;
const stageAllowed=id=>/^(web|deep):(plan|analyse|search:[0-3]|extract:(0|5)|answer:draft|answer:verify)$/.test(id);
const rates={"deepseek-v4-1-flash":[.0375,.15],"gemini-3-7-flash":[.09375,.46875]};
const reportedAliases={"deepseek-v4-1-flash":["deepseek-v4-1-flash","deepseek-v4.1-flash","deepseek/deepseek-v4-1-flash","deepseek/deepseek-v4.1-flash"],"gemini-3-7-flash":["gemini-3-7-flash","gemini-3.7-flash","gemini/gemini-3-7-flash","google/gemini-3-7-flash"]};
export function createResearchDiagnostic({env,fetcher=fetch,now=Date.now}){
 return async request=>{
  if(request.method!=="POST")return json(405,{code:"method"});
  if(now()>=DEADLINE||env("SUPABASE_URL")!==PROJECT)return json(410,{code:"closed"});
  const admin=adminKey(env);if(!admin||!await equals(request.headers.get("apikey"),admin))return json(403,{code:"admin_only"});
  const body=await boundedJson(new Response(request.body,{headers:request.headers}),1024).catch(()=>null);
  if(!body||Object.keys(body).length!==2||body.run!==RUN||!["web","deep","status"].includes(body.action))return json(400,{code:"invalid_run"});
  const key=env("GENAPI_API_KEY"),tavily=env("TAVILY_API_KEY");if(typeof key!=="string"||!key.trim()||typeof tavily!=="string"||!tavily.trim())return json(503,{code:"not_configured"});
  const db=PROJECT+"/rest/v1/"+TABLE,headers={apikey:admin,"Content-Type":"application/json",Accept:"application/json"};
  const allowed=id=>[RUN,"web","deep"].includes(id)||stageAllowed(id);
  const valid=id=>{if(!allowed(id))throw Error("invalid_stage");};
  async function get(id){valid(id);const r=await fetcher(db+"?id=eq."+encodeURIComponent(id)+"&select=id,record",{method:"GET",headers,redirect:"error",signal:AbortSignal.timeout(10000)});if(!r.ok)throw Error("db_get");const x=await boundedJson(r,262144);if(!Array.isArray(x)||x.length>1||x.length===1&&x[0].id!==id)throw Error("db_shape");return x[0]?.record??null;}
  async function claim(id,record){valid(id);const r=await fetcher(db,{method:"POST",headers:{...headers,Prefer:"return=minimal"},body:JSON.stringify({id,record}),redirect:"error",signal:AbortSignal.timeout(10000)});if(r.status===409)return false;if(r.status!==201)throw Error("claim_unknown");return true;}
  async function patch(id,record){valid(id);const r=await fetcher(db+"?id=eq."+encodeURIComponent(id),{method:"PATCH",headers:{...headers,Prefer:"return=representation"},body:JSON.stringify({record}),redirect:"error",signal:AbortSignal.timeout(10000)});if(!r.ok)throw Error("patch_failed");const a=await boundedJson(r,262144);if(a.length!==1||a[0].id!==id)throw Error("patch_failed");}
  const balance=async()=>{const res=await fetcher(BALANCE,{method:"GET",headers:{Authorization:"Bearer "+key,Accept:"application/json"},redirect:"error",signal:AbortSignal.timeout(10000)});if(!res.ok)throw Error("balance");return cleanNumber((await boundedJson(res)).balance);};
  try{
   if(body.action==="status"){const run=await get(RUN);if(!run)return json(404,{code:"not_started"});return json(200,{web:await get("web"),deep:await get("deep")});}
   const mode=body.action;let run=await get(RUN);
   if(mode==="web"){
    if(run)return json(409,{code:"already_claimed"});
    const before=await balance();if(before===null||before<BUDGET)return json(402,{code:"balance_unverified_or_below_budget"});
    if(!await claim(RUN,{before,budget:BUDGET,credits:CREDITS}))return json(409,{code:"already_claimed"});
    run={before};
   }else{
    if(!run)return json(409,{code:"web_required"});
    if(await get("deep"))return json(409,{code:"already_claimed"});
    const web=await get("web");if(web?.status!=="success")return json(409,{code:"web_unverified_no_more_calls"});
   }
   if(!await claim(mode,{status:"running"}))return json(409,{code:"already_claimed"});
   const web=mode==="deep"?await get("web"):null;
   let estimate=web?.estimatedTotal??0,creditTotal=web?.creditTotal??0,active=null;
   const stages=[],storeSources=[];
   const job={id:mode==="web"?"11111111-1111-4111-8111-111111111111":"22222222-2222-4222-8222-222222222222",user_id:"33333333-3333-4333-8333-333333333333",query:QUERY,phase:"plan",status:"running",mode,work:{},analysis:null};
   async function startStep(step,reserved){
    const id=mode+":"+step;if(!stageAllowed(id)||creditTotal+reserved>CREDITS)throw Error("credit_limit");
    if(!await claim(id,{status:"claimed",reserved}))throw Error("duplicate_stage_no_retry");
    active={id,step,reserved,used:false,meta:{step,status:"claimed",reserved}};return id;
   }
   async function endStep(status,actual=null){
    if(!active)return;
    if(actual!==null){const n=cleanNumber(actual);if(n===null||creditTotal+n>CREDITS)throw Error("credit_limit");creditTotal+=n;}
    const meta={...active.meta,status,actualCredits:actual};
    await patch(active.id,meta);stages.push(meta);active=null;
   }
   const store={
    rpc:async(name,p)=>{
      if(name==="research_begin_call")return startStep(p.p_step,p.p_credits);
      if(name==="research_finish_step"){
       if(p.p_call!==null&&p.p_call!==active?.id)throw Error("stage_mismatch");
       if(active)await endStep("success",p.p_actual??(active.reserved?active.reserved:null));
       storeSources.push(...p.p_sources.map(x=>({...x,id:crypto.randomUUID()})));
       job.work=p.p_work;job.phase=p.p_phase;job.status=p.p_phase==="ready"?"ready":"running";if(p.p_analysis)job.analysis=p.p_analysis;
       return null;
      }
      throw Error("synthetic_store_scope");
    },sources:async()=>storeSources,job:async()=>job,
    rest:async(path,method,p)=>{if(method!=="PATCH")throw Error("scope");if(path.startsWith("research_calls")){if(active)await endStep(p.status==="succeeded"?"success":"unknown",p.actual??null);}else if(path.startsWith("research_jobs"))Object.assign(job,p);else throw Error("scope");return null;},
    patch:async(id,p)=>{if(id!==job.id)throw Error("scope");Object.assign(job,p);return null;}
   };
   async function actual(url,init){
    if(!active||active.used)throw Error("provider_without_claim");active.used=true;
    if(url===GEN){
     if(!["plan","analyse","answer:draft","answer:verify"].includes(active.step)||init.method!=="POST"||init.headers.Authorization!=="Bearer "+key)throw Error("model_scope");
     const p=JSON.parse(init.body),rate=rates[p.model];
     if(!rate||!Array.isArray(p.messages)||!Number.isInteger(p.max_tokens)||p.max_tokens<=0||p.max_tokens>4096||p.stream!==false)throw Error("model_contract");
     const projected=(enc.encode(JSON.stringify(p.messages)).length+2048)/1000*rate[0]+p.max_tokens/1000*rate[1];
     const before=await balance();if(before===null||before<projected||estimate+projected>BUDGET||Math.max(0,run.before-before)+projected>BUDGET)throw Error("budget_limit");
     estimate+=projected;active.meta.estimate=Number(projected.toFixed(4));active.meta.model=p.model;
     const response=await fetcher(url,init);active.meta.http=response.status;
     if(!response.ok)return response;
     const data=await boundedJson(response.clone());const model=data.model,usage=data.usage||{};
     active.meta.reportedModel=typeof model==="string"&&/^[a-zA-Z0-9._/-]{1,100}$/.test(model)?model:null;
     active.meta.inputTokens=safeInt(usage.prompt_tokens);active.meta.outputTokens=safeInt(usage.completion_tokens);active.meta.requestedMax=p.max_tokens;
     if(!reportedAliases[p.model].includes(model))throw Error("reported_model_mismatch");
     return response;
    }
    if(url===TAV+"search"||url===TAV+"extract"){
     if(init.method!=="POST"||init.headers.Authorization!=="Bearer "+tavily||!(active.step.startsWith("search:")&&url.endsWith("search")||active.step.startsWith("extract:")&&url.endsWith("extract")))throw Error("tavily_scope");
     const p=JSON.parse(init.body);if(p.include_usage!==true||creditTotal+active.reserved>CREDITS)throw Error("credit_limit");
     const response=await fetcher(url,init);active.meta.http=response.status;
     if(response.ok){const data=await boundedJson(response.clone());active.meta.resultCount=Array.isArray(data.results)?data.results.length:0;active.meta.reportedCredits=cleanNumber(data.usage?.credits);}
     return response;
    }
    throw Error("external_destination");
   }
   let resultStatus="unknown",citationCount=0,stopPhase=null;
   try{
    for(let i=0;i<12&&job.status==="running";i++)await researchStep(job,{env,fetcher:actual,store});
    if(job.status!=="ready")throw Error("research_unverified");
    // Grounded chat reads only the synthetic in-memory job and sources; no
    // actual research_jobs, users, chats or messages are queried or modified.
    const fakeEnv=k=>k==="SUPABASE_URL"?FAKE:k==="SUPABASE_SERVICE_ROLE_KEY"?"synthetic-not-a-key":undefined;
    let draftCalls=0;
    const fakeFetch=async(url,init)=>{
      if(url.startsWith(FAKE+"/rest/v1/research_jobs?"))return json(200,[job]);
      if(url.startsWith(FAKE+"/rest/v1/research_sources?"))return json(200,storeSources);
      if(url===FAKE+"/rest/v1/rpc/research_answer_claim")return json(200,{claimed:true,id:"synthetic-answer-receipt"});
      if(url.startsWith(FAKE+"/rest/v1/research_calls?id=eq.synthetic-answer-receipt")&&init.method==="PATCH")return json(200,[]);
      throw Error("synthetic_store_scope");
    };
    const provider=async payload=>{
     const step=draftCalls++===0?"answer:draft":"answer:verify";if(draftCalls>2)throw Error("duplicate_answer");
     await startStep(step,0);
     try{
      const r=await actual(GEN,{method:"POST",headers:{Authorization:"Bearer "+key,Accept:"application/json","Content-Type":"application/json"},body:JSON.stringify(payload),redirect:"error",signal:AbortSignal.timeout(60000)});
      if(!r.ok)throw Error("provider_http");const data=await boundedJson(r);await endStep("success");return data;
     }catch(e){await endStep("unknown");throw e;}
    };
    const result=await groundedChat({body:{researchId:job.id,answerRequestId:"44444444-4444-4444-8444-444444444444",model:"deepseek"},user:{id:job.user_id},env:fakeEnv,fetcher:fakeFetch,provider,messages:[{role:"user",content:QUERY}]});
    citationCount=Array.isArray(result.citations)?result.citations.length:0;
    if(!result.content||citationCount<1)throw Error("unverified_answer");
    resultStatus="success";
   }catch{stopPhase=job.phase;if(active){try{await endStep("unknown");}catch{}}}
   const after=await balance().catch(()=>null);
   const summary={status:resultStatus,mode,estimatedTotal:Number(estimate.toFixed(4)),creditTotal,observedBalanceDelta:after===null?null:Number((run.before-after).toFixed(6)),sources:storeSources.length,citationCount,stopPhase,stages};
   await patch(mode,summary);return json(200,summary);
  }catch{return json(503,{code:"diagnostic_unverified_no_retry"});}
 };
}
