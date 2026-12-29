// Isolated quick-chat gateway candidate. Production entry intentionally has NO payment/provider
// adapters until actual wallet/receipt/stream capability is verified and approved.
import {authenticatedUser,AuthError} from "../_shared/auth.mjs";
import {textCatalog,resolveTextModel,correctedModelMatches} from "../genapi/text-catalog.mjs";
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const MODEL=/^[a-z0-9][a-z0-9-]{0,80}$/;
const PROVIDER_ID=/^[A-Za-z0-9_.:-]{1,160}$/;
const ALIASES={chatgpt:"gpt-6-sol",deepseek:"deepseek-v4-1-flash",gemini:"gemini-3-7-flash"};
const exact=(x,keys)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
const sha=async s=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(s))),v=>v.toString(16).padStart(2,"0")).join("");
function context(auth,id){
 try{const p=auth.split(".")[1];if(!p||p.length>8192)throw Error();const c=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(p.replace(/-/g,"+").replace(/_/g,"/")),v=>v.charCodeAt(0))));
  if(c.sub!==id||!UUID.test(id)||c.role!=="authenticated"||c.client_id!=null||!UUID.test(c.session_id)||!["aal1","aal2"].includes(c.aal)||!Number.isFinite(c.exp)||c.exp<=Date.now()/1000)throw Error();
  return {owner:id,session:c.session_id,aal:c.aal};
 }catch{throw new AuthError(403,"Denied");}
}
async function boundedJSON(request,limit=32768){
 const raw=request.headers.get("content-length");if(raw!==null&&(!/^\d{1,10}$/.test(raw)||+raw>limit)||!request.body)throw Error("body");
 const decoder=new TextDecoder("utf-8",{fatal:true}),reader=request.body.getReader();let s="",n=0;
 try{for(;;){const {done,value}=await reader.read();if(done)break;n+=value.length;if(n>limit)throw Error("body");s+=decoder.decode(value,{stream:true});}s+=decoder.decode();return JSON.parse(s);}
 catch(e){await reader.cancel().catch(()=>{});throw e;}finally{reader.releaseLock();}
}
const outputType=r=>(r.headers.get("content-type")||"").split(";")[0].trim().toLowerCase();
function tokenUsage(value,depth=0){
 if(!value||typeof value!=="object"||Array.isArray(value)||depth>2||Object.keys(value).length>32)throw Error("unverified usage");
 const out={};
 for(const [k,v] of Object.entries(value)){
  if(!/^[a-z][a-z0-9_]{0,63}$/.test(k)||["constructor","prototype","__proto__"].includes(k))throw Error("usage key");
  if(Number.isSafeInteger(v)&&v>=0&&v<=100000000)out[k]=v;
  else if(v===null)out[k]=null;
  else out[k]=tokenUsage(v,depth+1);
 }
 if(depth===0&&(!Number.isSafeInteger(out.prompt_tokens)||!Number.isSafeInteger(out.completion_tokens)||!Number.isSafeInteger(out.total_tokens)||out.total_tokens!==out.prompt_tokens+out.completion_tokens))throw Error("usage totals");
 return out;
}
function matchModel(value,route){return value===route||correctedModelMatches(value,route);}
export async function* parseGenapiStream(response,route){
 if(!response.ok||outputType(response)!=="text/event-stream"||!response.body)throw Error("provider stream unavailable");
 const reader=response.body.getReader(),decoder=new TextDecoder("utf-8",{fatal:true});
 let pending="",bytes=0,total=0,frames=0,providerId=null,usage=null,finished=false,doneMarker=false,modelSeen=false;
 function frame(line){
  if(line===""||line.startsWith(":"))return null;
  if(++frames>4096||!line.startsWith("data: ")||doneMarker)throw Error("stream framing");
  const payload=line.slice(6);if(payload==="[DONE]"){doneMarker=true;return null;}
  if(payload.length>32768)throw Error("stream frame");
  const j=JSON.parse(payload);
  if(!j||typeof j!=="object"||Array.isArray(j)||j.error!=null)throw Error("provider error");
  if(j.model!==undefined){if(typeof j.model!=="string"||!matchModel(j.model,route))throw Error("model mismatch");modelSeen=true;}
  if(j.id!==undefined){if(typeof j.id!=="string"||!PROVIDER_ID.test(j.id)||providerId!==null&&providerId!==j.id)throw Error("provider receipt mismatch");providerId=j.id;}
  if(j.usage!=null){if(usage!==null)throw Error("duplicate usage");usage=tokenUsage(j.usage);}
  if(!Array.isArray(j.choices)||j.choices.length>1)throw Error("provider choices");
  if(j.choices.length===0){if(j.usage==null)throw Error("empty chunk");return null;}
  const c=j.choices[0];if(!c||c.index!==0||finished)throw Error("provider choice");
  const d=c.delta;if(!d||typeof d!=="object"||Array.isArray(d)||d.tool_calls!=null||d.function_call!=null||d.role!=null&&d.role!=="assistant")throw Error("provider delta");
  if(c.finish_reason!=null){if(!["stop","length"].includes(c.finish_reason))throw Error("provider exit");finished=true;}
  if(d.content==null)return null;
  if(typeof d.content!=="string"||d.content.length>16384||total+d.content.length>100000)throw Error("provider text");
  if(!modelSeen||!providerId)throw Error('unbound provider delta');total+=d.content.length;return d.content||null;
 }
 try{
  for(;;){const {done,value}=await reader.read();if(done)break;bytes+=value.length;if(bytes>512000)throw Error("provider budget");pending+=decoder.decode(value,{stream:true});
   let i;while((i=pending.indexOf("\n"))>=0){const line=pending.slice(0,i).replace(/\r$/,"");pending=pending.slice(i+1);const text=frame(line);if(text)yield {type:"delta",text};}
   if(pending.length>32768)throw Error("stream line");
  }
  pending+=decoder.decode();if(pending){const text=frame(pending.replace(/\r$/,""));if(text)yield {type:"delta",text};}
  // Documentation describes a delta stream, not guaranteed final usage or correlated billing ID.
  // Never synthesize usage, merge different model IDs, or infer payment from a [DONE] marker alone.
  if(!doneMarker||!finished||!modelSeen||!providerId||!usage||total===0)throw Error("unverified provider receipt");
  yield {type:"receipt",providerId,usage};
 }catch(e){await reader.cancel().catch(()=>{});throw e;}finally{reader.releaseLock();}
}
const disabled={version:1,enabled:false,billingReady:false,streamReady:false,modelIds:[]};
export function createQuickChatHandler({env=name=>Deno.env.get(name),fetcher=fetch,admission=null,provider=null,keepAlive=null}={}){
 const capable=()=>env("QUICK_CHAT_GATEWAY_ENABLED")==="true"&&admission!==null&&provider!==null&&typeof keepAlive==="function";
 return async request=>{
  const headers={"cache-control":"private, no-store","x-content-type-options":"nosniff","vary":"Origin"};
  const json=(x,status=200)=>Response.json(x,{status,headers});
  // Home-screen native widget only. No CORS origins, external embed or arbitrary chat action.
  if(request.headers.get("origin")||request.method!=="POST"||outputType(request)!=="application/json")return json({state:"denied"},403);
  let body;try{body=await boundedJSON(request);}catch{return json({state:"invalid"},400);}
  if(!exact(body,body?.action==="capability"?["action"]:["action","requestId","modelId","question"])||!["capability","ask"].includes(body.action))return json({state:"invalid"},400);
  if(body.action==="ask"&&(!UUID.test(body.requestId)||!MODEL.test(body.modelId)||typeof body.question!=="string"||!body.question.trim()||body.question.length>6000))return json({state:"invalid"},400);
  try{
   const url=new URL(env("SUPABASE_URL")||""),local=env("QUICK_CHAT_LOCAL_FIXTURE")==="true"&&url.protocol==="http:"&&url.hostname==="127.0.0.1"&&url.port==="54321";
   if(url.protocol!=="https:"&&!local||url.username||url.password||url.pathname!=="/"||url.search||url.hash)return json({state:"unavailable"},503);
   const v=await authenticatedUser(request,env,fetcher,{allowUnlisted:true}),scope=context(v.authorization,v.user.id);
   if(!capable())return body.action==="capability"?json(disabled):json({state:"unavailable"},503);
   // Adapter must check real current session, per-model stream receipt proof and billing availability.
   const live=await admission.capability(scope);
   if(live?.enabled!==true||live.billingReady!==true||live.streamReady!==true||!Array.isArray(live.modelIds)||live.modelIds.length>100)return body.action==="capability"?json(disabled):json({state:"unavailable"},503);
   const catalog=textCatalog(env,scope.owner).models.filter(x=>x.available).map(x=>x.id);
   const modelIds=[...new Set(live.modelIds.filter(x=>typeof x==="string"&&catalog.includes(x)))];
   if(body.action==="capability")return json({version:1,enabled:true,billingReady:true,streamReady:true,modelIds});
   if(!modelIds.includes(body.modelId))return json({state:"unavailable"},503);
   const m=resolveTextModel(body.modelId,env,scope.owner);if(!m||m.unavailable||m.id!==body.modelId)return json({state:"unavailable"},503);
   const route=m.alias?ALIASES[m.alias]:m.route;if(!route)return json({state:"unavailable"},503);
   const question=body.question.trim(),requestId=body.requestId,modelId=body.modelId,fingerprint=await sha(JSON.stringify({requestId,modelId,question}));
   // Atomically reserve unified wallet funds and claim the request. This adapter is NOT
   // installed in production; its exact receipt and tariff contract must be independently verified.
   const reserved=await admission.reserve({...scope,requestId,modelId,route,fingerprint,inputBytes:new TextEncoder().encode(question).length});
   if(reserved?.state!=="admitted")return json({state:reserved?.state==="balance"?"balance":"unavailable"},reserved?.state==="balance"?402:409);
   if(!UUID.test(reserved.claimId)||!UUID.test(reserved.holdId)||reserved.route!==route||!Number.isSafeInteger(reserved.maxTokens)||reserved.maxTokens<1||reserved.maxTokens>2048)return json({state:"unavailable"},409);
   const binding={...scope,requestId,modelId,route,claimId:reserved.claimId,holdId:reserved.holdId};
   // The DB transition proves one dispatch slot, rechecks wallet hold/current session; no replay.
   let marked;try{marked=await admission.markDispatch(binding);}catch{return json({state:"unknown"},409);}
   if(marked?.state!=="dispatching")return json({state:"unavailable"},409);
   let detached=false,deferred=false;
   const stream=new ReadableStream({
    start(controller){
     const emit=(event,extra)=>{if(detached)return;try{controller.enqueue(new TextEncoder().encode("event: "+event+"\ndata: "+JSON.stringify({requestId,modelId,...extra})+"\n\n"));}catch{detached=true;}};
     const job=Promise.resolve().then(async()=>{
      let settlementConfirmed=false;
      try{
       if(!deferred)throw Error("durable continuation unavailable");
       const response=await provider.open({route,question,maxTokens:reserved.maxTokens});
       let receipt=null,visible=true;
       for await(const part of parseGenapiStream(response,route)){
        if(part.type==="delta"){if(visible&&await admission.current(scope)!==true)visible=false;if(visible)emit("delta",{text:part.text});}else receipt=part;
       }
       if(!receipt)throw Error("receipt unavailable");
       // A provider id/usage tuple is evidence, not a financial receipt. Adapter reconciles
       // against actual provider usage and atomically settles the exact wallet hold before done.
       const paid=await admission.settle({...binding,providerId:receipt.providerId,usage:receipt.usage});
       if(paid?.state!=="settled"||!UUID.test(paid.receiptId))throw Error("settlement unavailable");settlementConfirmed=true;
       // If the user logged out while the provider ran, settle safely but never emit a new answer.
       if(!visible||await admission.current(scope)!==true){emit("error",{code:"denied"});return;}
       emit("done",{receiptId:paid.receiptId});
      }catch{if(!settlementConfirmed)try{await admission.unknown(binding);}catch{}emit("error",{code:"unknown"});}
      finally{if(!detached)try{controller.close();}catch{}}
     });
     try{keepAlive(job);deferred=true;}catch{deferred=false;}
    },
    cancel(){detached=true;}
   });
   return new Response(stream,{status:200,headers:{...headers,"content-type":"text/event-stream; charset=utf-8","x-accel-buffering":"no"}});
  }catch(e){return json({state:e instanceof AuthError?"denied":"unavailable"},e instanceof AuthError?(e.status===401?401:403):503);}
 };
}
