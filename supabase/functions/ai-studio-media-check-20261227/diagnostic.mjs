import {mediaTaskAction} from "./media-task-runtime.mjs";
const RUN="media-check-20261227-2253", TABLE="ai_studio_media_check_20261227";
const PROJECT="https://zzjfceazpjpavnyyigek.supabase.co", API="https://api.gen-api.ru/api/v1/";
const OWNER="11111111-1111-4111-8111-111111111111", DEADLINE=Date.parse("2026-12-27T21:15:00Z");
const BUDGET=55;
const enc=new TextEncoder();
const json=(status,body)=>new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json","Cache-Control":"no-store"}});
function adminKey(env){try{const key=JSON.parse(env("SUPABASE_SECRET_KEYS")||"{}").default;return typeof key==="string"&&key.startsWith("sb_secret_")?key:null;}catch{return null;}}
async function equal(a,b){if(typeof a!=="string"||typeof b!=="string"||a.length>512||b.length<16||b.length>512)return false;const [x,y]=await Promise.all([a,b].map(v=>crypto.subtle.digest("SHA-256",enc.encode(v))));let d=0;const m=new Uint8Array(x),n=new Uint8Array(y);for(let i=0;i<32;i++)d|=m[i]^n[i];return d===0;}
async function boundedJSON(response,limit=262144){
 if(Number(response.headers.get("content-length")||0)>limit)throw Error("oversize");
 const reader=response.body?.getReader();if(!reader)return null;
 const chunks=[];let total=0;try{for(;;){const {done,value}=await reader.read();if(done)break;total+=value.length;if(total>limit){await reader.cancel();throw Error("oversize");}chunks.push(value);}}finally{reader.releaseLock();}
 const bytes=new Uint8Array(total);let at=0;for(const c of chunks){bytes.set(c,at);at+=c.length;}return JSON.parse(new TextDecoder().decode(bytes));
}
const cases=Object.freeze([
 {id:"11111111111111111111111111111111",name:"image",slug:"recraft-v4-1",estimate:1.75,input:{action:"media",model:"image",prompt:"Simple geometric blue circle on a plain white background."}},
 {id:"22222222222222222222222222222222",name:"speech",slug:"gen-tts",estimate:.9,input:{action:"media-v2",model:"audio",audioEngine:"gen-tts",voiceId:"gen-tts-female",prompt:"Проверка синтеза речи."}},
 {id:"33333333333333333333333333333333",name:"text_video",slug:"gemini-omni-flash-1-2",estimate:21,input:{action:"media-v2",model:"video",mode:"text",prompt:"Silent simple geometric animation: a blue circle gently moves across a plain white background. No music, no dialogue.",duration:3,resolution:"360p",aspectRatio:"16:9"}},
 {id:"44444444444444444444444444444444",name:"image_video",slug:"gemini-omni-flash-1-2",estimate:21,input:{action:"media-v2",model:"video",mode:"image",prompt:"Silent simple animation, blue circle moves gently to the right. No sound, no music.",duration:3,resolution:"360p"}}
]);
function crc32(bytes){let crc=-1;for(const b of bytes){crc^=b;for(let i=0;i<8;i++)crc=(crc>>>1)^((crc&1)?0xedb88320:0);}return (crc^-1)>>>0;}
function u32(n){return Uint8Array.of(n>>>24,n>>>16,n>>>8,n);}
function cat(...arrays){const bytes=new Uint8Array(arrays.reduce((n,a)=>n+a.length,0));let at=0;for(const a of arrays){bytes.set(a,at);at+=a.length;}return bytes;}
function chunk(name,data){const type=enc.encode(name),body=cat(type,data);return cat(u32(data.length),body,u32(crc32(body)));}
export async function syntheticPng(){
 const w=256,h=256,raw=new Uint8Array(h*(w*3+1));for(let y=0;y<h;y++)for(let x=0;x<w;x++){const at=y*(w*3+1)+1+x*3,blue=(x-128)**2+(y-128)**2<72**2;raw[at]=blue?32:255;raw[at+1]=blue?100:255;raw[at+2]=blue?224:255;}
 const compressed=new Uint8Array(await new Response(new Blob([raw]).stream().pipeThrough(new CompressionStream("deflate"))).arrayBuffer());
 const bytes=cat(Uint8Array.of(137,80,78,71,13,10,26,10),chunk("IHDR",cat(u32(w),u32(h),Uint8Array.of(8,2,0,0,0))),chunk("IDAT",compressed),chunk("IEND",new Uint8Array()));
 let text="";for(const b of bytes)text+=String.fromCharCode(b);return "data:image/png;base64,"+btoa(text);
}
const safeBalance=v=>typeof v==="number"&&Number.isFinite(v)?v:null;
const statusCode=e=>Number.isSafeInteger(e?.status)&&e.status>=400&&e.status<=599?e.status:null;
const allowedResult=value=>{try{const u=new URL(value);return u.protocol==="https:"&&["api.gen-api.ru","gen-api.storage.yandexcloud.net"].includes(u.hostname)&&!u.username&&!u.password&&!u.port&&!u.hash&&u.pathname!=="/";}catch{return false;}};
function magic(kind,b){
 if(kind==="image")return b.length>=12&&((b[0]===137&&b[1]===80&&b[2]===78&&b[3]===71)||(b[0]===255&&b[1]===216&&b[2]===255)||(String.fromCharCode(...b.slice(0,4))==="RIFF"&&String.fromCharCode(...b.slice(8,12))==="WEBP"));
 if(kind==="speech")return b.length>=3&&(String.fromCharCode(...b.slice(0,3))==="ID3"||b[0]===255&&(b[1]&224)===224);
 return b.length>=12&&String.fromCharCode(...b.slice(4,8))==="ftyp";
}
async function inspectResult(fetcher,c,url){
 if(!allowedResult(url))return {verified:false};
 let response;
 try{
  response=await fetcher(url,{method:"GET",headers:{Range:"bytes=0-63"},redirect:"manual",signal:AbortSignal.timeout(10000)});
  if([301,302,303,307,308].includes(response.status)){
   const next=new URL(response.headers.get("location")||"",url).href;await response.body?.cancel();if(!allowedResult(next))return {verified:false};response=await fetcher(next,{method:"GET",headers:{Range:"bytes=0-63"},redirect:"error",signal:AbortSignal.timeout(10000)});
  }
  if(![200,206].includes(response.status)||!response.body)return {verified:false,http:response.status};
  const reader=response.body.getReader(),head=new Uint8Array(64);let used=0;try{while(used<64){const {value,done}=await reader.read();if(done)break;const snippet=value.slice(0,64-used);head.set(snippet,used);used+=snippet.length;}}finally{await reader.cancel().catch(()=>{});reader.releaseLock();}
  return {verified:magic(c.name,head.slice(0,used)),http:response.status};
 }catch{return {verified:false};}
}
export function createMediaDiagnostic({env,fetcher=fetch,now=Date.now}){
 const localEnv=k=>({GENAPI_MEDIA_TASKS_OWNER_IDS:OWNER,GENAPI_MEDIA_TASKS_ENABLED:"true",GENAPI_MEDIA_TASKS_MAX_ESTIMATE_RUB:"55",GENAPI_MEDIA_TASKS_MODELS:"recraft-v4-1,gen-tts,gemini-omni-flash-1-2",GENAPI_MEDIA_TASKS_IMAGE_INPUT:"true"})[k];
 return async request=>{
  if(request.method!=="POST")return json(405,{code:"method"});
  if(now()>=DEADLINE||env("SUPABASE_URL")!==PROJECT)return json(410,{code:"closed"});
  const admin=adminKey(env);if(!admin||!await equal(request.headers.get("apikey"),admin))return json(403,{code:"admin_only"});
  const body=await boundedJSON(request,1024).catch(()=>null);
  if(!body||Object.keys(body).length!==2||body.run!==RUN||!["start","status"].includes(body.action))return json(400,{code:"invalid_run"});
  const key=env("GENAPI_API_KEY");if(typeof key!=="string"||!key.trim())return json(503,{code:"not_configured"});
  const db=PROJECT+"/rest/v1/"+TABLE,dbHeaders={apikey:admin,"Content-Type":"application/json",Accept:"application/json"};
  const allowedIds=new Set([RUN,...cases.map(c=>c.id)]);
  const requireId=id=>{if(!allowedIds.has(id))throw Error("unknown_id");};
  async function get(id){requireId(id);const res=await fetcher(db+"?id=eq."+id+"&select=id,record",{method:"GET",headers:dbHeaders,redirect:"error",signal:AbortSignal.timeout(10000)});if(!res.ok)throw Error("get_failed");const rows=await boundedJSON(res);if(!Array.isArray(rows)||rows.length>1||rows.length===1&&rows[0].id!==id)throw Error("read_invalid");return rows[0]?.record??null;}
  async function claim(id,record){requireId(id);const res=await fetcher(db,{method:"POST",headers:{...dbHeaders,Prefer:"return=minimal"},body:JSON.stringify({id,record}),redirect:"error",signal:AbortSignal.timeout(10000)});if(res.status===409)return false;if(res.status!==201)throw Error("claim_unknown");return true;}
  async function patch(id,record,previous){requireId(id);const query=db+"?id=eq."+id+(previous?"&record->>status=eq."+previous:"");const res=await fetcher(query,{method:"PATCH",headers:{...dbHeaders,Prefer:"return=representation"},body:JSON.stringify({record}),redirect:"error",signal:AbortSignal.timeout(10000)});if(!res.ok)throw Error("patch_failed");const rows=await boundedJSON(res);if(!Array.isArray(rows)||rows.length!==1||rows[0].id!==id)throw Error("cas_failed");return rows[0].record;}
  async function provider(path,payload){const res=await fetcher(API+path,{method:payload===undefined?"GET":"POST",headers:{Authorization:"Bearer "+key,Accept:"application/json","Content-Type":"application/json"},body:payload===undefined?undefined:JSON.stringify(payload),redirect:"error",signal:AbortSignal.timeout(30000)});if(!res.ok)throw Object.assign(Error("provider_rejected"),{status:res.status});return await boundedJSON(res);}
  const balance=async()=>safeBalance((await provider("user")).balance);
  const scope=(u,id)=>{if(u!==OWNER||id===RUN||!allowedIds.has(id))throw Error("scope");};
  const store={
   get:async(u,id)=>{scope(u,id);return get(id);},
   claim:async(u,id,input,fingerprint)=>{scope(u,id);return claim(id,{id,user_id:u,kind:input.kind,model_id:input.input.slug,mode:input.input.mode,prompt:input.prompt,fingerprint,status:"dispatching",created_at:new Date(now()).toISOString(),urls:[]});},
   update:async(u,id,changes,states)=>{scope(u,id);const old=await get(id);if(!old||!states.includes(old.status))return null;return patch(id,{...old,...changes},old.status);}
  };
  const clean=(c,job,verified)=>({case:c.name,model:c.slug,status:job?.status??"not_started",requestId:job?.requestId??null,reportedCost:job?.reportedCost??null,hasResult:!!job?.urls?.length,byteSignature:verified??null});
  const action=(b,c,phase)=>{let paid=false;return mediaTaskAction({body:b,userId:OWNER,env:localEnv,store,secret:key,now,provider:async(path,payload)=>{
    if(path==="user"&&payload===undefined)return provider(path);
    if(phase==="submit"&&path==="networks/"+c.slug&&payload!==undefined&&!paid){paid=true;return provider(path,payload);}
    if(phase==="status"&&payload===undefined&&/^request\/get\/[0-9]{1,32}$/.test(path))return provider(path);
    throw Error("provider_scope");
  }});};
  try{
   if(body.action==="start"){
    const before=await balance();if(before===null||before<BUDGET)return json(402,{code:"balance_unverified_or_below_budget"});
    if(!await claim(RUN,{status:"starting",before,budget:BUDGET}))return json(409,{code:"already_claimed"});
    let planned=0;const results=[];
    for(const c of cases){
     const input={...c.input};if(c.name==="image_video")input.imageData=await syntheticPng();
     try{
      const quote=await action({action:"media-task-quote",id:c.id,input},c,"quote");
      const estimate=quote.estimate.providerRub,current=await balance();
      if(estimate!==c.estimate||planned+estimate>BUDGET||current===null||Math.max(0,before-current)+estimate>BUDGET){results.push({...clean(c,null),reason:"budget_or_quote"});break;}
      planned+=estimate;
      const out=await action({action:"media-task-create",id:c.id,input,quoteTicket:quote.quoteTicket},c,"submit");
      results.push(clean(c,out.job));
      if(out.job.status!=="processing"||!out.job.requestId)break;
     }catch(e){results.push({...clean(c,null),reason:"request_unverified",http:statusCode(e)});break;}
    }
    const after=await balance().catch(()=>null);
    const delta=after===null?null:Math.round((before-after)*1000000)/1000000;
    await patch(RUN,{status:"submitted",before,budget:BUDGET,planned,observedBalanceDelta:delta,results},"starting");
    return json(200,{results,planned,observedBalanceDelta:delta});
   }
   const run=await get(RUN);if(!run)return json(404,{code:"not_started"});
   const results=[];
   for(const c of cases){
    const row=await get(c.id);if(!row){results.push(clean(c,null));continue;}
    const r=await action({action:"media-task-status",id:c.id},c,"status");
    let signature=null;
    if(r.job.status==="success"&&r.job.urls?.length)signature=await inspectResult(fetcher,c,r.job.urls[0]);
    results.push({...clean(c,r.job,signature),checkError:r.checkError??null});
   }
   const after=await balance().catch(()=>null),delta=after===null?null:Math.round((run.before-after)*1000000)/1000000;
   // Persist check metadata only; never expose or store result URLs in the run summary.
   if(run.status==="submitted"||run.status==="checked")await patch(RUN,{...run,status:"checked",results,observedBalanceDelta:delta},run.status);
   return json(200,{results,planned:run.planned??null,observedBalanceDelta:delta});
  }catch{return json(503,{code:"diagnostic_unverified_no_retry"});}
 };
}
