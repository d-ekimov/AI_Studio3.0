// Temporary administrator-only diagnostic. No user chats, no arbitrary prompts,
// no dynamic models, one durable claim, hard-coded 100 output tokens, no retries.
const RUN="grok-check-20261227-2233";
const DEADLINE=Date.parse("2026-12-27T20:05:00Z");
const PROJECT="https://zzjfceazpjpavnyyigek.supabase.co";
const TABLE="ai_studio_grok_check_20261227";
const PROXY="https://proxy.gen-api.ru/v1/chat/completions";
const BALANCE="https://api.gen-api.ru/api/v1/user";
const routes=Object.freeze({
 "grok-4":["grok-4","grok-4"],
 "grok-4-1":["grok-4-1","grok-4.1-fast-reasoning","grok-4-1-fast-reasoning"],
 "grok-4-3":["grok-4-3","grok-4.3"],
 "grok-4-7":["grok-4-7","grok-4.7"],
});
const enc=new TextEncoder();
const json=(status,body)=>new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json","Cache-Control":"no-store"}});
async function equals(a,b){
 if(typeof a!=="string"||typeof b!=="string"||a.length>512||b.length<16||b.length>512)return false;
 const [x,y]=await Promise.all([a,b].map(v=>crypto.subtle.digest("SHA-256",enc.encode(v))));
 let diff=0;const m=new Uint8Array(x),n=new Uint8Array(y);
 for(let i=0;i<32;i++)diff|=m[i]^n[i];
 return diff===0;
}
function adminKey(env){
 try{const keys=JSON.parse(env("SUPABASE_SECRET_KEYS")||"{}");const key=keys.default;return typeof key==="string"&&key.startsWith("sb_secret_")?key:null;}catch{return null;}
}
async function boundedJSON(response,limit=65536){
 if(Number(response.headers.get("content-length")||0)>limit)throw Error("oversize");
 const reader=response.body?.getReader();if(!reader)return null;
 const chunks=[];let total=0;
 try{for(;;){const {done,value}=await reader.read();if(done)break;total+=value.length;if(total>limit){await reader.cancel();throw Error("oversize");}chunks.push(value);}}
 finally{reader.releaseLock();}
 const bytes=new Uint8Array(total);let at=0;for(const c of chunks){bytes.set(c,at);at+=c.length;}
 return JSON.parse(new TextDecoder().decode(bytes));
}
const safeRef=v=>typeof v==="string"&&/^[A-Za-z0-9._:/-]{1,140}$/.test(v)?v:null;
const safeInt=v=>Number.isSafeInteger(v)&&v>=0&&v<=10000000?v:null;
function metadata(slug,res,data){
 const providerRef=safeRef(typeof data?.id==="number"?String(data.id):data?.id??data?.request_id);
 const reportedModel=safeRef(data?.model);
 const usage=data?.usage??{},inputTokens=safeInt(usage.prompt_tokens),outputTokens=safeInt(usage.completion_tokens),totalTokens=safeInt(usage.total_tokens);
 const finishReason=safeRef(data?.choices?.[0]?.finish_reason);
 const content=data?.choices?.[0]?.message?.content;
 const hasText=typeof content==="string"&&content.trim().length>0||Array.isArray(content)&&content.some(v=>v?.type==="text"&&typeof v.text==="string"&&v.text.trim());
 const correct=routes[slug].some(v=>reportedModel===v||reportedModel==="grok/"+v);
 let status="unverified";
 if(!res.ok)status=[400,401,402,403,404,415,422,429].includes(res.status)&&!providerRef?"rejected":"ambiguous";
 else if(!correct)status="model_mismatch";
 else if(outputTokens!==null&&outputTokens>100)status="cap_exceeded";
 else if(!hasText)status="no_visible_text";
 else status=outputTokens===null?"answer_cap_unverified":"answer";
 return {slug,http:res.status,status,providerRef,reportedModel,finishReason,inputTokens,outputTokens,totalTokens};
}
export function createDiagnostic({env,fetcher=fetch,now=Date.now}){
 const providerHeaders=key=>({Authorization:"Bearer "+key,Accept:"application/json","Content-Type":"application/json"});
 const dbHeaders=key=>({apikey:key,"Content-Type":"application/json",Prefer:"return=minimal"});
 async function balance(key){
  const res=await fetcher(BALANCE,{method:"GET",headers:providerHeaders(key),redirect:"error",signal:AbortSignal.timeout(10000)});
  if(!res.ok)return null;const body=await boundedJSON(res);
  return typeof body?.balance==="number"&&Number.isFinite(body.balance)?body.balance:null;
 }
 async function one(slug,key){
  try{
   const res=await fetcher(PROXY,{method:"POST",headers:providerHeaders(key),redirect:"error",signal:AbortSignal.timeout(35000),
    body:JSON.stringify({model:slug,messages:[{role:"user",content:"Reply exactly OK."}],max_tokens:100,stream:false})});
   let data=null;try{data=await boundedJSON(res);}catch{}
   return metadata(slug,res,data);
  }catch{return {slug,http:null,status:"ambiguous",providerRef:null,reportedModel:null,finishReason:null,inputTokens:null,outputTokens:null,totalTokens:null};}
 }
 return async request=>{
  if(request.method!=="POST")return json(405,{code:"method"});
  if(now()>=DEADLINE||env("SUPABASE_URL")!==PROJECT)return json(410,{code:"closed"});
  const admin=adminKey(env);
  if(!admin||!await equals(request.headers.get("apikey"),admin))return json(403,{code:"admin_only"});
  const body=await boundedJSON(request,1024).catch(()=>null);
  if(!body||Object.keys(body).length!==1||body.run!==RUN)return json(400,{code:"invalid_run"});
  const providerKey=env("GENAPI_API_KEY");
  if(typeof providerKey!=="string"||!providerKey.trim())return json(503,{code:"not_configured"});
  let before=null;try{before=await balance(providerKey);}catch{}
  if(before===null||before<8)return json(402,{code:"balance_unverified_or_below_budget"});
  // DB unique key is durable across isolates. Claim first, no external call on conflict or error.
  let claim;
  try{claim=await fetcher(PROJECT+"/rest/v1/"+TABLE,{method:"POST",headers:dbHeaders(admin),
    body:JSON.stringify({id:RUN}),redirect:"error",signal:AbortSignal.timeout(10000)});}catch{return json(503,{code:"claim_unknown"});}
  if(claim.status!==201)return json(claim.status===409?409:503,{code:claim.status===409?"already_claimed":"claim_failed"});
  const results=await Promise.all(Object.keys(routes).map(slug=>one(slug,providerKey)));
  let after=null;try{after=await balance(providerKey);}catch{}
  const observedBalanceDelta=after===null?null:Math.round((before-after)*1000000)/1000000;
  const receipt={results,observedBalanceDelta};
  let saved=false;
  try{
   const update=await fetcher(PROJECT+"/rest/v1/"+TABLE+"?id=eq."+RUN,{method:"PATCH",headers:dbHeaders(admin),redirect:"error",signal:AbortSignal.timeout(10000),
    body:JSON.stringify({results:receipt,completed_at:new Date(now()).toISOString()})});
   saved=update.ok;
  }catch{}
  return json(200,{...receipt,saved});
 };
}
