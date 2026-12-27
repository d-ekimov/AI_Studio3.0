// Runtime-only owner pilot; all configuration is server-owned and absent by default.
// No asset resolver or unverified voice values may enter the deployed handler.
import {DEFAULT_MEDIA_V2_POLICY,MEDIA_V2_MODELS,MediaV2Error} from "./media-v2.mjs";
const encoder=new TextEncoder(), decoder=new TextDecoder();
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const list=(raw,valid)=>{if(typeof raw!=="string"||!raw.trim())return [];const items=raw.split(",").map(x=>x.trim());return items.every(valid)?items:[];};
const fail=(status,message)=>{throw new MediaV2Error(status,message);};
// Public GenAPI voice enum 2026-12-27: all named presets deprecated/retiring,
// Custom requires an unverified identifier. Never use native ElevenLabs IDs by inference.
const VERIFIED_VOICES=Object.freeze([]);
const RATE=Object.freeze({"360p":7,"720p":20,"1080p":31,"4k":61});
const MIN_BALANCE_MARGIN=2; // provider balance headroom; estimate is not a reservation or guarantee.
const MAX_ESTIMATE_RUB=1000;
const TTL=5*60*1000;
const enc=bytes=>btoa(String.fromCharCode(...bytes)).replace(/=/g,"").replace(/\+/g,"-").replace(/\//g,"_");
const dec=value=>Uint8Array.from(atob(value.replace(/-/g,"+").replace(/_/g,"/")),c=>c.charCodeAt(0));
export function runtimePolicy(env,userId){
 const owners=list(env("GENAPI_MEDIA_V2_OWNER_IDS"),x=>uuid.test(x)),models=list(env("GENAPI_MEDIA_V2_MODELS"),x=>Object.values(MEDIA_V2_MODELS).includes(x));
 const raw=env("GENAPI_MEDIA_V2_MAX_ESTIMATE_RUB"), cap=typeof raw==="string"&&/^\d{1,4}(?:\.\d{1,2})?$/.test(raw)?Number(raw):0;
 if(env("GENAPI_MEDIA_V2_ENABLED")!=="true"||!owners.includes(userId)||!(cap>0&&cap<=MAX_ESTIMATE_RUB))return DEFAULT_MEDIA_V2_POLICY;
 const videoEnabled=models.includes(MEDIA_V2_MODELS.video), voiceCatalog=models.includes(MEDIA_V2_MODELS.audio)?VERIFIED_VOICES:[];
 return {enabled:videoEnabled||voiceCatalog.length>0,videoEnabled,voiceCatalog,publicAssetHosts:[],maxEstimateRub:cap};
}
export function estimateMediaV2(input,policy){
 if(!policy.enabled)fail(403,"Новый медиа-адаптер пока недоступен.");
 const {slug,payload,mode}=input;
 let providerRub;
 if(slug===MEDIA_V2_MODELS.video&&mode==="text"&&policy.videoEnabled===true&&RATE[payload.resolution]&&Number.isInteger(payload.duration)&&payload.duration>=3&&payload.duration<=15)providerRub=RATE[payload.resolution]*payload.duration;
 else if(slug===MEDIA_V2_MODELS.audio&&policy.voiceCatalog?.length&&["turbo","standard"].includes(mode))providerRub=(mode==="turbo"?10:20)*Math.ceil([...payload.text].length/1000);
 else fail(403,"Этот режим ещё не имеет подтверждённой стоимости.");
 const appEstimateRub=Math.ceil(providerRub*105)/100;
 if(!Number.isFinite(appEstimateRub)||appEstimateRub>policy.maxEstimateRub)fail(403,"Оценка стоимости превышает лимит закрытого теста.");
 return {currency:"RUB",providerRub,appEstimateRub,estimateOnly:true,unreconciled:true};
}
export function createMediaV2Confirmations(now=Date.now){
 const consumed=new Map(), busy=new Set();
 const key=secret=>crypto.subtle.importKey("raw",encoder.encode("genapi-media-v2-quote:"+secret),{name:"HMAC",hash:"SHA-256"},false,["sign","verify"]);
 const fingerprint=async input=>enc(new Uint8Array(await crypto.subtle.digest("SHA-256",encoder.encode(JSON.stringify(input)))));
 async function issue(secret,userId,input,estimate){
  const expiresAt=now()+TTL;
  const body=enc(encoder.encode(JSON.stringify({version:2,userId,fingerprint:await fingerprint(input),estimate,expiresAt,nonce:crypto.randomUUID()})));
  const sig=enc(new Uint8Array(await crypto.subtle.sign("HMAC",await key(secret),encoder.encode(body))));
  return {version:2,quoteTicket:body+"."+sig,expiresAt,estimate};
 }
 async function claim(secret,userId,input,estimate,ticket){
  let q;
  try{
   if(typeof ticket!=="string"||ticket.length>4096)throw Error();
   const [body,sig,extra]=ticket.split(".");
   if(!body||!sig||extra!==undefined||!await crypto.subtle.verify("HMAC",await key(secret),dec(sig),encoder.encode(body)))throw Error();
   q=JSON.parse(decoder.decode(dec(body)));
   if(q.version!==2||q.userId!==userId||!Number.isFinite(q.expiresAt)||q.expiresAt<=now()||q.expiresAt>now()+TTL||!uuid.test(q.nonce)||q.fingerprint!==await fingerprint(input)||JSON.stringify(q.estimate)!==JSON.stringify(estimate))throw Error();
  }catch{fail(403,"Подтверди актуальную оценку стоимости перед отправкой.");}
  for(const [nonce,expiry] of consumed)if(expiry<=now())consumed.delete(nonce);
  if(consumed.has(q.nonce)||busy.has(userId)||consumed.size>=10000)fail(409,"Эта отправка уже обрабатывалась. Проверь историю; автоматический повтор запрещён.");
  // Best effort within one isolate; durable reservation/idempotency remains a rollout blocker.
  consumed.set(q.nonce,q.expiresAt);busy.add(userId);
  return ()=>busy.delete(userId);
 }
 return {issue,claim};
}
export function sufficientProviderBalance(result,estimate){
 // Official /api/v1/user: balance is a number. Do not retain or return other PII.
 return typeof result?.balance==="number"&&Number.isFinite(result.balance)&&result.balance>=estimate.providerRub*MIN_BALANCE_MARGIN;
}
