// Owner-directed media tasks. One provider dispatch per durable task ID, never auto-retry.
import {mediaV2Input,mediaV2Catalog,MEDIA_V2_MODELS,MediaV2Error} from "./media-v2.mjs";
const enc=new TextEncoder(),dec=new TextDecoder();
const idRE=/^[a-f0-9]{32}$/;
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const requestRE=/^[0-9]{1,32}$/;
const bad=(status,message)=>{throw new MediaV2Error(status,message);};
const allowed=(raw)=>String(raw||"").split(",").map(s=>s.trim());
const retired=new Set(["alice","rachel","aria","roger","sarah","laura","charlie","george","callum","river","liam","charlotte","matilda","will","jessica","eric","chris","brian","daniel","lily","bill","custom","xb7hh8msujpsbsdyk0k2"]);
const GEN_TTS="gen-tts";
const GEN_TTS_VOICES=Object.freeze({"gen-tts-male":"male","gen-tts-female":"female"});
const VIDEO_RATES={"360p":7,"720p":20,"1080p":31,"4k":61};
const plain=v=>v!==null&&typeof v==="object"&&!Array.isArray(v);
const allFields=(obj,keys)=>plain(obj)&&Object.keys(obj).every(k=>keys.includes(k));
function text(v,n){if(typeof v!=="string"||!v.trim()||v.length>n||v.includes("\0"))bad(400,"Некорректный текст.");return v.trim();}
function ownerPolicy(env,userId,registered=false){
 const owner=uuid.test(userId)&&(allowed(env("GENAPI_MEDIA_TASKS_OWNER_IDS")).includes(userId)||(registered===true&&env("GENAPI_MEDIA_TASKS_ALL_REGISTERED")==="true"));
 const max=Number(env("GENAPI_MEDIA_TASKS_MAX_ESTIMATE_RUB")||0);
 const enabled=owner&&env("GENAPI_MEDIA_TASKS_ENABLED")==="true"&&Number.isFinite(max)&&max>0&&max<=1000;
 const allowedModels=allowed(env("GENAPI_MEDIA_TASKS_MODELS"));
 let voices=[];
 if(enabled&&allowedModels.includes(MEDIA_V2_MODELS.audio)){
   // Server-owned exact GenAPI voice mappings, separately verified and approved at deployment.
   // Do not infer native-provider identifiers or use expired preset names.
   try{const raw=JSON.parse(env("GENAPI_MEDIA_TASKS_VERIFIED_VOICES_JSON")||"[]");
   if(Array.isArray(raw)&&raw.length<=100)voices=raw.filter(v=>plain(v)&&["id","label","value"].every(k=>typeof v[k]==="string"&&!retired.has(v[k].trim().toLowerCase())));}
   catch{}
 }
 const videoEnabled=enabled&&allowedModels.includes(MEDIA_V2_MODELS.video);
 const imageEnabled=enabled&&allowedModels.includes("recraft-v4-1");
 const policy={enabled,videoEnabled,voiceCatalog:voices,publicAssetHosts:[]};
 return {enabled,imageEnabled,videoEnabled,genTtsEnabled:enabled&&allowedModels.includes(GEN_TTS),policy,max,imageToVideo:videoEnabled&&env("GENAPI_MEDIA_TASKS_IMAGE_INPUT")==="true"};
}
export function mediaTaskCatalog(env,userId,store,registered=false){
 const p=ownerPolicy(env,userId,registered);
 const enabled=p.enabled&&!!store;
 const v2=mediaV2Catalog({...p.policy,enabled});
 return {...v2,enabled,taskVersion:1,quoteRequired:true,maxEstimateRub:enabled?p.max:null,image:{model:"recraft-v4-1",available:enabled&&p.imageEnabled,variant:"flash",width:1024,height:1024,outputCount:1,providerRub:1.75},
 video:{...v2.video,modes:v2.video.modes.map(m=>m.id==="image"?{...m,available:enabled&&p.imageToVideo,maxInputBytes:1048576,inputFormats:["png","jpg","webp"]}:m)},
 audio:{...v2.audio,reason:v2.audio.available?null:"voice_catalog_unverified"},
 audioAlternative:{model:GEN_TTS,available:enabled&&p.genTtsEnabled,voices:[{id:"gen-tts-male",label:"GenAPI TTS · мужской"},{id:"gen-tts-female",label:"GenAPI TTS · женский"}],providerRubPer1000:0.9,maxCharacters:1500,outputFormat:"mp3",speed:1},resultHosts:["api.gen-api.ru","gen-api.storage.yandexcloud.net"]};
}
function inputImage(data){
 // Base64 URI of bytes selected explicitly by the owner; never forward a supplied URL.
 const match=typeof data==="string"&&data.match(/^data:image\/(png|jpeg|webp);base64,([A-Za-z0-9+/]+={0,2})$/);
 if(!match||match[2].length>1398104)bad(400,"Выбери PNG, JPEG или WEBP до 1 МиБ.");
 let bytes;try{bytes=atob(match[2]);}catch{bad(400,"Некорректный файл.");}
 if(bytes.length<12||bytes.length>1048576||btoa(bytes)!==match[2])bad(400,"Некорректный размер или кодировка файла.");
 const at=(i)=>bytes.charCodeAt(i);
 const png=[137,80,78,71,13,10,26,10].every((v,i)=>at(i)===v);
 const jpg=at(0)===255&&at(1)===216&&at(2)===255;
 const webp=bytes.slice(0,4)==="RIFF"&&bytes.slice(8,12)==="WEBP";
 if(!(match[1]==="png"&&png||match[1]==="jpeg"&&jpg||match[1]==="webp"&&webp))bad(400,"Формат файла не соответствует содержимому.");
 return data;
}
async function prepare(body,env,userId,registered=false){
 const policy=ownerPolicy(env,userId,registered);
 if(!policy.enabled)bad(403,"Медиа-генерации не включены для этого аккаунта.");
 if(!plain(body))bad(400,"Некорректный запрос.");
 let input,providerRub,kind=body.model;
 if(kind==="image"){
   if(!policy.imageEnabled)bad(403,"Генерация изображений не включена.");
   if(!allFields(body,["action","model","prompt"])||body.action!=="media")bad(400,"Недопустимые параметры изображения.");
   input={slug:"recraft-v4-1",mode:"flash",payload:{prompt:text(body.prompt,6000),model:"flash",width:1024,height:1024,enable_safey_checker:true}};
   providerRub=1.75;
 }else if(kind==="audio"&&body.audioEngine===GEN_TTS){
   // Explicit alternate engine, never an Eleven v4 substitution. Only documented permanent voices.
   if(!policy.genTtsEnabled)bad(403,"TTS by GenAPI не включён.");
   if(!allFields(body,["action","model","audioEngine","prompt","voiceId"])||body.action!=="media-v2"||typeof body.voiceId!=="string"||!Object.hasOwn(GEN_TTS_VOICES,body.voiceId))bad(400,"Недопустимый голос или параметры TTS.");
   const prompt=text(body.prompt,1500);
   input={slug:GEN_TTS,mode:"tts",payload:{text:prompt,voice_id:GEN_TTS_VOICES[body.voiceId],audio_format:"mp3",speed:1,ruaccent:true,is_sync:false}};
   providerRub=0.9*Math.ceil([...prompt].length/1000);
 }else if(kind==="video"&&body.mode==="image"){
   if(!policy.imageToVideo||!allFields(body,["action","model","mode","prompt","resolution","duration","imageData"])||body.action!=="media-v2")bad(403,"Видео из изображения пока недоступно.");
   if(!Object.hasOwn(VIDEO_RATES,body.resolution)||!Number.isInteger(body.duration)||body.duration<3||body.duration>15)bad(400,"Недопустимые параметры видео.");
   input={slug:MEDIA_V2_MODELS.video,mode:"image",payload:{prompt:text(body.prompt,6000),resolution:body.resolution,duration:body.duration,is_sync:false,image_urls:[inputImage(body.imageData)]}};
   providerRub=VIDEO_RATES[body.resolution]*body.duration;
 }else{
   input=await mediaV2Input(body,userId,policy.policy);
   if(kind==="video"&&input.mode==="text")providerRub=VIDEO_RATES[input.payload.resolution]*input.payload.duration;
   else if(kind==="audio")providerRub=(input.mode==="turbo"?10:20)*Math.ceil([...input.payload.text].length/1000);
   else bad(403,"Режим не подтверждён.");
 }
 if(!Number.isFinite(providerRub)||providerRub<=0||providerRub>policy.max)bad(403,"Публичная оценка превышает лимит закрытого теста.");
 return {kind,input,providerRub,prompt:text(body.prompt,kind==="audio"?3000:6000)};
}
const b64=bytes=>btoa(String.fromCharCode(...bytes)).replace(/=/g,"").replace(/\+/g,"-").replace(/\//g,"_");
const unb64=value=>Uint8Array.from(atob(value.replace(/-/g,"+").replace(/_/g,"/")),c=>c.charCodeAt(0));
const fingerprint=async input=>b64(new Uint8Array(await crypto.subtle.digest("SHA-256",enc.encode(JSON.stringify(input)))));
const ttl=300000;
async function key(secret){return crypto.subtle.importKey("raw",enc.encode("genapi-media-task-v1:"+secret),{name:"HMAC",hash:"SHA-256"},false,["sign","verify"]);}
async function quote(secret,owner,id,input,now){
 const expiresAt=now()+ttl;
 const payload=b64(enc.encode(JSON.stringify({version:1,owner,id,digest:await fingerprint(input),expiresAt})));
 const sig=b64(new Uint8Array(await crypto.subtle.sign("HMAC",await key(secret),enc.encode(payload))));
 return {quoteTicket:payload+"."+sig,expiresAt,estimate:{currency:"RUB",providerRub:input.providerRub,estimateOnly:true}};
}
async function verify(secret,owner,id,input,value,now){
 try{
   if(typeof value!=="string"||value.length>2048)throw Error();
   const [payload,sig,extra]=value.split(".");
   if(extra!==undefined||!payload||!sig||!await crypto.subtle.verify("HMAC",await key(secret),unb64(sig),enc.encode(payload)))throw Error();
   const parsed=JSON.parse(dec.decode(unb64(payload)));
   if(parsed.version!==1||parsed.owner!==owner||parsed.id!==id||parsed.digest!==await fingerprint(input)||!Number.isFinite(parsed.expiresAt)||parsed.expiresAt<=now()||parsed.expiresAt>now()+ttl)throw Error();
 }catch{bad(403,"Подтверди актуальную оценку задачи.");}
}
function safeUrls(result){
 const raw=result.result??result.output??[];
 return (Array.isArray(raw)?raw:[raw]).map(x=>typeof x==="string"?x:x?.url).filter(v=>{
   if(typeof v!=="string"||v.length>8192||/[\s\\]/.test(v))return false;
   try{const u=new URL(v);return u.protocol==="https:"&&["api.gen-api.ru","gen-api.storage.yandexcloud.net"].includes(u.hostname)&&!u.username&&!u.password&&!u.port&&!u.hash&&u.pathname!=="/";}catch{return false;}
 }).slice(0,8);
}
const lifecycle=new Set(["dispatching","processing","unknown","success","error","result_unavailable","archived_unknown"]);
const cleanCost=(data)=>{
 const raw=data.cost; // Only an explicit provider cost, not a local estimate.
 const value=typeof raw==="number"||typeof raw==="string"?String(raw):"";
 return /^\d{1,12}(?:\.\d{1,12})?$/.test(value)?value:null;
};
function safeRow(row,now){
 if(!row||!idRE.test(row.id)||!lifecycle.has(row.status))bad(502,"Запись задачи недоступна.");
 const status=row.status==="dispatching"&&now()-Date.parse(row.created_at)>120000?"unknown":row.status;
 return {id:row.id,kind:row.kind,modelId:row.model_id,mode:row.mode,createdAt:Date.parse(row.created_at),status,requestId:row.request_id??null,urls:Array.isArray(row.urls)?safeUrls({result:row.urls}):[],reportedCost:row.reported_cost??null,prompt:row.prompt};
}
export function createMediaTaskStore(client){
 const read=async(request)=>{const {data,error}=await request;if(error)bad(503,"Хранилище задач недоступно.");return data;};
 return {
   get:(owner,id)=>read(client.from("media_generation_tasks").select("*").eq("user_id",owner).eq("id",id).maybeSingle()),
   list:async(owner,before)=>{let q=client.from("media_generation_tasks").select("*").eq("user_id",owner).eq("archived",false).order("created_at",{ascending:false}).order("id",{ascending:false}).limit(5);
      if(before)q=q.lt("created_at",before);return read(q);},
   async claim(owner,id,request,digest){
    const row=await read(client.rpc("media_task_claim",{p_user:owner,p_id:id,p_kind:request.kind,p_model:request.input.slug,p_mode:request.input.mode,p_prompt:request.prompt,p_fingerprint:digest}));
    return Array.isArray(row)&&row.length===1&&row[0].claimed===true;
   },
   async budgetSnapshot(){
    const rows=await read(client.rpc("media_budget_snapshot_v2",{}));
    if(!Array.isArray(rows)||rows.length!==1||!Number.isSafeInteger(rows[0].revision)||typeof rows[0].observed_at!=="string"||!Number.isFinite(Date.parse(rows[0].observed_at)))bad(503,"Не удалось подтвердить состояние общего баланса.");
    return rows[0];
   },
   async claimReserved(owner,id,request,digest,balance,snapshot){
    const rows=await read(client.rpc("media_task_claim_reserved_v2",{p_user:owner,p_id:id,p_kind:request.kind,p_model:request.input.slug,p_mode:request.input.mode,p_prompt:request.prompt,p_fingerprint:digest,p_estimate:request.providerRub,p_balance:balance,p_revision:snapshot.revision,p_observed_at:snapshot.observed_at}));
    if(!Array.isArray(rows)||rows.length!==1||typeof rows[0].claimed!=="boolean")bad(503,"Не удалось подтвердить резерв общего баланса.");
    return rows[0];
   },
   async validateReserved(owner,id,balance){
    return (await read(client.rpc("media_task_validate_reserved_v2",{p_user:owner,p_id:id,p_balance:balance})))===true;
   },
   async update(owner,id,patch,expectedStatuses){
    return read(client.from("media_generation_tasks").update(patch).eq("user_id",owner).eq("id",id).eq("archived",false).in("status",expectedStatuses).select("*").maybeSingle());
   },
   async archive(owner,id,reviewed){const {data,error}=await client.rpc("media_task_archive",{p_user:owner,p_id:id,p_reviewed:reviewed});if(error){if(error.code==="P0001"&&error.message==="gallery_cleanup_required")bad(409,"Сначала удалите облачные копии этой задачи из галереи.");bad(503,"Хранилище задач недоступно.");}return data;}
 };
}
export async function mediaTaskAction({body,userId,registered=false,env,store,provider,secret,now=Date.now}){
 const action=body.action;
 const reservation=typeof store?.budgetSnapshot==="function"&&typeof store?.claimReserved==="function"&&typeof store?.validateReserved==="function";
 if(action==="media-task-catalog"){
   if(env("GENAPI_MEDIA_TASKS_ALL_REGISTERED")==="true"){
     try{if(!reservation)throw Error("budget_guard");await store.budgetSnapshot();}
     catch{return mediaTaskCatalog(k=>k==="GENAPI_MEDIA_TASKS_ENABLED"?"false":env(k),userId,store,registered);}
   }
   return mediaTaskCatalog(env,userId,store,registered);
 }
 if(!store||!ownerPolicy(env,userId,registered).enabled)bad(403,"Медиа-задачи пока недоступны.");
 if(action==="media-task-list"){
   if(!allFields(body,["action","before"])||body.before!==undefined&&(typeof body.before!=="string"||!Number.isFinite(Date.parse(body.before))))bad(400,"Некорректная страница.");
   const rows=await store.list(userId,body.before);
   return {jobs:rows.map(r=>safeRow(r,now)),nextBefore:rows.length===5?rows.at(-1).created_at:null};
 }
 if(typeof body.id!=="string"||!idRE.test(body.id))bad(400,"Некорректный идентификатор задачи.");
 const existing=await store.get(userId,body.id);
 if(action==="media-task-archive"){
   if(!allFields(body,["action","id","reviewed"])||body.reviewed!==undefined&&typeof body.reviewed!=="boolean")bad(400,"Некорректный запрос.");
   if(!existing)bad(404,"Задача не найдена.");
   if(existing.archived)return {id:body.id,archived:true};
   if(!await store.archive(userId,body.id,body.reviewed===true))bad(409,"Нельзя удалить выполняющуюся или непроверенную задачу.");
   return {id:body.id,archived:true};
 }
 if(action==="media-task-status"){
   if(!allFields(body,["action","id"]))bad(400,"Некорректный запрос.");
   if(!existing||existing.archived)bad(404,"Задача не найдена.");
   // GET only. Never repeat a paid generation. Preserve persisted successes on failed checks.
   if(!existing.request_id||existing.status==="error")return {job:safeRow(existing,now)};
   if(!requestRE.test(existing.request_id))bad(502,"Некорректная квитанция.");
   try{
     const result=await provider("request/get/"+existing.request_id,undefined);
     const returned=result.id??result.request_id;
     if(String(returned)!==existing.request_id||result.model!==undefined&&result.model!==existing.model_id)throw Error("receipt_mismatch");
     const urls=safeUrls(result);
     let status;
     if(result.status==="success")status=urls.length?"success":"result_unavailable";
     else if(["error","failed"].includes(result.status))status="error";
     else if(["processing","pending","queue","queued","created","running","waiting","in_progress"].includes(result.status))status="processing";
     else throw Error("unknown_status");
     // Do not downgrade a previously completed result if a stale status arrives.
     const previous=existing.status;
     if(["success","result_unavailable"].includes(previous)&&!["success","result_unavailable"].includes(status))return {job:safeRow(existing,now),checkError:"stale_status"};
     const patched=await store.update(userId,body.id,{status,urls:status==="success"?urls:[],reported_cost:cleanCost(result)??existing.reported_cost},[previous]);
     return {job:safeRow(patched??await store.get(userId,body.id),now)};
   }catch{return {job:safeRow(existing,now),checkError:"status_unverified"};}
 }
 if(!["media-task-quote","media-task-create"].includes(action))bad(400,"Неизвестное действие.");
 if(!allFields(body,action==="media-task-quote"?["action","id","input"]:["action","id","input","quoteTicket"]))bad(400,"Некорректный запрос.");
 const input=await prepare(body.input,env,userId,registered);
 const digest=await fingerprint(input);
 if(existing){
   if(existing.fingerprint!==digest||existing.archived)bad(409,"Идентификатор уже использован.");
   if(action==="media-task-create")return {job:safeRow(existing,now)};
   bad(409,"Задача уже существует; проверь историю.");
 }
 if(action==="media-task-quote")return quote(secret,userId,body.id,input,now);
 await verify(secret,userId,body.id,input,body.quoteTicket,now);
 if(env("GENAPI_MEDIA_TASKS_ALL_REGISTERED")==="true"&&!reservation)bad(503,"Защита общего баланса недоступна.");
 // A server-side revision token precedes the fresh balance read. Concurrent
 // claims invalidate stale observations; the database sums all unresolved reserves.
 const snapshot=reservation?await store.budgetSnapshot():null;
 const balance=await provider("user",undefined);
 if(typeof balance.balance!=="number"||!Number.isFinite(balance.balance)||balance.balance<input.providerRub*2)bad(402,"Недостаточно подтверждённого баланса GenAPI.");
 const decision=reservation?await store.claimReserved(userId,body.id,input,digest,balance.balance,snapshot):{claimed:await store.claim(userId,body.id,input,digest)};
 if(!decision.claimed){
   const current=await store.get(userId,body.id);
   if(current&&current.fingerprint===digest&&!current.archived)return {job:safeRow(current,now)};
   if(["insufficient_balance","balance_unverified"].includes(decision.reason))bad(402,"Недостаточно свободного подтверждённого баланса GenAPI с учётом других задач.");
   if(decision.reason==="balance_stale")bad(409,"Баланс изменился. Проверь оценку повторно; генерация не запускалась.");
   bad(409,"Есть другая незавершённая задача или конфликт.");
 }
 // The claimed row exists, but a second fresh balance check immediately
 // precedes any paid POST. Failure here is proven unsent, so no provider retry.
 if(reservation){
   let allowed=false;
   try{
     const fresh=await provider("user",undefined);
     if(typeof fresh.balance==="number"&&Number.isFinite(fresh.balance)&&fresh.balance>=input.providerRub*2)allowed=await store.validateReserved(userId,body.id,fresh.balance);
   }catch{}
   if(!allowed){
     await store.update(userId,body.id,{status:"error",reported_cost:"0"},["dispatching"]);
     bad(402,"Недостаточно свободного подтверждённого баланса GenAPI. Генерация не запускалась.");
   }
 }
 let providerResult;
 try{
   providerResult=await provider("networks/"+input.input.slug,input.input.payload);
   const requestId=String(providerResult.request_id??providerResult.id??"");
   if(!requestRE.test(requestId))throw Error("missing_receipt");
   const row=await store.update(userId,body.id,{status:"processing",request_id:requestId},["dispatching"]);
   if(!row)throw Error("save_receipt_failed");
   return {job:safeRow(row,now)};
 }catch{
   // Any ambiguous upstream or save failure may have incurred a charge.
   // Do not resend and do not invent a request ID.
   const row=await store.update(userId,body.id,{status:"unknown"},["dispatching"]);
   return {job:safeRow(row??await store.get(userId,body.id),now)};
 }
}
