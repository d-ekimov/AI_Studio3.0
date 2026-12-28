// Server-only interface. This module is preview code; disabled by default.
// Never expose serviceRoleKey to a frontend or log token/URL/response bodies.
import {createPrivateGalleryPreview} from './private-gallery-preview.mjs';
const ID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const TASK=/^[0-9a-f]{32}$/,SHA=/^[0-9a-f]{64}$/;
const BUCKET='ai-studio-private-gallery';
const MAX=48000000;
const own=(x,k)=>Object.hasOwn(x,k);
const exact=(x,keys)=>x!==null&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).length===keys.length&&keys.every(k=>own(x,k));
const validIndex=x=>Number.isInteger(x)&&x>=0&&x<=7;
const fail=()=>{throw Error('unavailable');};
function originBase(input){const u=new URL(input);if(u.protocol!=='https:'||!/^([a-z0-9]{1,64})\.supabase\.co$/.test(u.hostname)||u.port||u.username||u.password||u.pathname!=='/'||u.search||u.hash)fail();return u.origin;}
async function bytesBounded(response,max,minimum=0){
 if(!response.body)fail();
 const len=response.headers.get('content-length');
 if(len!==null&&(!/^\d{1,10}$/.test(len)||Number(len)>max||Number(len)<minimum))fail();
 const reader=response.body.getReader(),chunks=[];let total=0;
 try{for(;;){const {done,value}=await reader.read();if(done)break;total+=value.length;if(total>max)fail();chunks.push(value);}}
 catch(e){await reader.cancel().catch(()=>{});throw e;}finally{reader.releaseLock();}
 if(total<minimum||(len!==null&&Number(len)!==total))fail();
 const out=new Uint8Array(total);let off=0;for(const c of chunks){out.set(c,off);off+=c.length;}return out;
}
async function jsonBounded(response,max=262144){if(!response.ok)fail();return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(await bytesBounded(response,max)));}
async function storageError(response){
 try{return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(await bytesBounded(response,8192)));}catch{return null;}
}
function missingObject(status,e){
 if(![400,404].includes(status)||!e||typeof e!=='object')return false;
 if(e.code==='NoSuchKey')return true;
 const code=String(e.statusCode??e.httpStatusCode??'');
 return code==='404'&&['object not found','not_found'].includes(String(e.error??e.code??'').toLowerCase())&&['object not found','the resource was not found'].includes(String(e.message??'').toLowerCase());
}
function alreadyExists(status,e){
 if(![400,409].includes(status)||!e||typeof e!=='object')return false;
 if(e.code==='ResourceAlreadyExists')return true;
 return String(e.statusCode??e.httpStatusCode??'')==='409'&&['the resource already exists','asset already exists','resource already exists'].includes(String(e.message??'').toLowerCase());
}

function parseVerifiedClaims(token,owner){
 const pieces=token.split('.');if(pieces.length!==3||pieces[1].length>32768)fail();
 const p=pieces[1].replace(/-/g,'+').replace(/_/g,'/');const raw=atob(p+'='.repeat((4-p.length%4)%4));
 const claims=JSON.parse(new TextDecoder().decode(Uint8Array.from(raw,c=>c.charCodeAt(0))));
 if(claims.sub!==owner||claims.role!=='authenticated'||!ID.test(claims.session_id||'')||!['aal1','aal2'].includes(claims.aal)||claims.client_id!=null||!Number.isFinite(claims.exp)||claims.exp<=Date.now()/1000)fail();
 return {owner,session:claims.session_id,aal:claims.aal};
}
const digest=async b=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',b))).map(x=>x.toString(16).padStart(2,'0')).join('');
function objectPath(key,owner){
 if(typeof key!=='string'||!key.startsWith(owner+'/')||!new RegExp('^'+owner+'/[0-9a-f]{32}/[0-7]/[0-9a-f]{64}\\.(png|jpg|webp|mp4|mp3)$').test(key))fail();
 return key.split('/').map(encodeURIComponent).join('/');
}
function validCursor(c){return exact(c,['taskId','index','createdAt'])&&TASK.test(c.taskId||'')&&validIndex(c.index)&&typeof c.createdAt==='string'&&c.createdAt.length<=40&&!Number.isNaN(Date.parse(c.createdAt));}
function safePage(data,limit){
 if(!exact(data,['rows','next'])||!Array.isArray(data.rows)||data.rows.length>limit)fail();
 const ids=new Set();
 for(const r of data.rows){
  if(!exact(r,['taskId','index','kind','bytes','mime','createdAt','model','mode','reportedProviderCost','userChargeMinor'])||!TASK.test(r.taskId||'')||!validIndex(r.index)||!['image','audio','video'].includes(r.kind)||!Number.isSafeInteger(r.bytes)||r.bytes<12||r.bytes>MAX||typeof r.mime!=='string'||!['image/png','image/jpeg','image/webp','video/mp4','audio/mpeg'].includes(r.mime)||typeof r.createdAt!=='string'||Number.isNaN(Date.parse(r.createdAt))||typeof r.model!=='string'||r.model.length>100||typeof r.mode!=='string'||r.mode.length>100||r.userChargeMinor!==null||(r.reportedProviderCost!==null&&(typeof r.reportedProviderCost!=='string'||!/^\d{1,12}(\.\d{1,12})?$/.test(r.reportedProviderCost))))fail();
  const id=r.taskId+':'+r.index;if(ids.has(id))fail();ids.add(id);
 }
 if(data.next!==null){if(!validCursor(data.next)||data.rows.length!==limit)fail();const last=data.rows.at(-1);if(last.taskId!==data.next.taskId||last.index!==data.next.index||last.createdAt!==data.next.createdAt)fail();}
 return data;
}
export function createGalleryHandler({enabled=false,readOnly=false,baseUrl,publishableKey,serviceRoleKey,allowedOrigin=null,fetcher=fetch,sourceFetch=fetch}={}){
 let base=null;try{base=originBase(baseUrl);}catch{}
 const available=enabled===true&&base&&typeof publishableKey==='string'&&publishableKey.length>5&&typeof serviceRoleKey==='string'&&serviceRoleKey.length>5&&publishableKey!==serviceRoleKey;
 function headers(token,key){return {apikey:key,Authorization:'Bearer '+token,'Content-Type':'application/json',Accept:'application/json'};}
 async function rpc(name,args,token,key){return jsonBounded(await fetcher(base+'/rest/v1/rpc/'+name,{method:'POST',headers:headers(token,key),body:JSON.stringify(args),redirect:'error',signal:AbortSignal.timeout(15000)}));}
 async function verify(token){
  const u=await jsonBounded(await fetcher(base+'/auth/v1/user',{method:'GET',headers:headers(token,publishableKey),redirect:'error',signal:AbortSignal.timeout(10000)}));
  if(typeof u.id!=='string'||!ID.test(u.id))fail();return parseVerifiedClaims(token,u.id);
 }
 function safeHeaders(origin){const h={'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'};if(origin&&origin===allowedOrigin){h['Access-Control-Allow-Origin']=origin;h['Access-Control-Expose-Headers']='content-encoding, content-length, content-type, cache-control, x-content-type-options';h['Vary']='Origin';}return h;}
 function reply(state,status,origin,value=null){return new Response(JSON.stringify(value??{state}),{status,headers:{...safeHeaders(origin),'Content-Type':'application/json; charset=utf-8'}});}
 function serviceRpc(name,args){return rpc(name,args,serviceRoleKey,serviceRoleKey);}
 function scopedStore(ctx){const {owner,session,aal}=ctx;const sessionArgs={p_user:owner,p_session:session,p_aal:aal};function identity(x){if(x.owner!==owner||!TASK.test(x.task||'')||!validIndex(x.index))fail();return {p_user:owner,p_task:x.task,p_index:x.index};}
  return {
   beginImport:x=>serviceRpc('ai_gallery_worker_begin_v1',{...identity(x),...sessionArgs,p_claim:x.claimId}),
   privateReadKey:x=>serviceRpc('ai_gallery_worker_read_v1',{...identity(x),...sessionArgs}),
   beginDelete:x=>serviceRpc('ai_gallery_worker_remove_v1',{...identity(x),...sessionArgs,p_confirmed:x.confirmed}),
   completeImport:x=>serviceRpc('ai_gallery_worker_complete_import_v1',{...identity(x),p_claim:x.claimId,p_source_hash:x.sourceHash,p_key:x.key,p_sha:x.sha,p_bytes:x.bytes,p_mime:x.mime}),
   failImport:x=>serviceRpc('ai_gallery_worker_fail_import_v1',{...identity(x),p_claim:x.claimId,p_no_object_verified:x.noObjectVerified}),
   completeDelete:x=>serviceRpc('ai_gallery_worker_complete_delete_v1',{...identity(x),p_key:x.key,p_confirm_absent:x.confirmedAbsent}),
  };
 }
 function privateStorage(ctx){
  const authHeaders={apikey:serviceRoleKey,Authorization:'Bearer '+serviceRoleKey};
  async function verifyBucket(){const b=await jsonBounded(await fetcher(base+'/storage/v1/bucket/'+BUCKET,{headers:authHeaders,redirect:'error',signal:AbortSignal.timeout(10000)}));if(b.id!==BUCKET||b.public!==false)fail();}
  async function read({key,maxBytes}){
   if(!Number.isSafeInteger(maxBytes)||maxBytes<12||maxBytes>MAX)fail();
   await verifyBucket();
   const path=objectPath(key,ctx.owner);
   const response=await fetcher(base+'/storage/v1/object/authenticated/'+BUCKET+'/'+path,{headers:authHeaders,redirect:'error',signal:AbortSignal.timeout(30000)});
   if(response.status!==200)fail();
   const mime=(response.headers.get('content-type')||'').split(';')[0].trim().toLowerCase();
   return {bytes:await bytesBounded(response,maxBytes,12),mime};
  }
  async function putIfAbsent({key,bytes,mime,sha,private:priv}){
   if(priv!==true||!(bytes instanceof Uint8Array)||bytes.length<12||bytes.length>MAX||!SHA.test(sha)||await digest(bytes)!==sha)fail();
   await verifyBucket();
   const path=objectPath(key,ctx.owner);
   const response=await fetcher(base+'/storage/v1/object/'+BUCKET+'/'+path,{method:'POST',headers:{...authHeaders,'Content-Type':mime,'x-upsert':'false'},body:bytes,redirect:'error',signal:AbortSignal.timeout(30000)});
   if(!response.ok){const error=await storageError(response);if(!alreadyExists(response.status,error))fail();}else await response.body?.cancel().catch(()=>{});
   const proof=await read({key,maxBytes:bytes.length});
   if(proof.mime!==mime||proof.bytes.length!==bytes.length||await digest(proof.bytes)!==sha)fail();
   return {key,sha,bytes:bytes.length,mime,private:true};
  }
  async function removeAndConfirmAbsent({key}){
   await verifyBucket();const path=objectPath(key,ctx.owner);
   const result=await fetcher(base+'/storage/v1/object/'+BUCKET,{method:'DELETE',headers:{...authHeaders,'Content-Type':'application/json'},body:JSON.stringify({prefixes:[key]}),redirect:'error',signal:AbortSignal.timeout(30000)});
   if(!result.ok)fail();await result.body?.cancel().catch(()=>{});
   const check=await fetcher(base+'/storage/v1/object/authenticated/'+BUCKET+'/'+path,{headers:authHeaders,redirect:'error',signal:AbortSignal.timeout(10000)});
   if(check.ok){await check.body?.cancel().catch(()=>{});return {key,absent:false};}
   const absent=missingObject(check.status,await storageError(check));
   if(absent)await verifyBucket();
   return {key,absent};
  }
  return {read,putIfAbsent,removeAndConfirmAbsent};
 }
 return async function handle(request){
  const origin=request.headers.get('origin');
  if(origin&&origin!==allowedOrigin)return reply('denied',403,null);
  if(request.method==='OPTIONS'){if(!origin||!allowedOrigin)return reply('denied',403,origin);return new Response(null,{status:204,headers:{...safeHeaders(origin),'Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'authorization, content-type, apikey, cache-control'}});}
  if(!available)return reply('not_enabled',503,origin);
  if(request.method!=='POST')return reply('invalid',405,origin);
  const auth=request.headers.get('authorization')||'';
  if(!/^Bearer [A-Za-z0-9_.-]{20,65536}$/.test(auth))return reply('denied',401,origin);
  const token=auth.slice(7);let body,ctx;
  try{if((request.headers.get('content-type')||'').split(';')[0].trim().toLowerCase()!=='application/json')fail();body=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(await bytesBounded(request,4096)));}catch{return reply('invalid',400,origin);}
  try{ctx=await verify(token);}catch{return reply('denied',401,origin);}
  const authorize=async owner=>owner===ctx.owner&&await rpc('ai_gallery_authorize_v1',{p_expected:owner},token,publishableKey)===true;
  try{if(!await authorize(ctx.owner))return reply('denied',403,origin);}catch{return reply('denied',403,origin);}
  try{
   if(body?.action==='list'){
    if(!exact(body,['action','limit','cursor'])||!Number.isInteger(body.limit)||body.limit<1||body.limit>50||(body.cursor!==null&&!validCursor(body.cursor)))return reply('invalid',400,origin);
    const c=body.cursor;const args={p_expected:ctx.owner,p_limit:body.limit,p_before_time:c?.createdAt??null,p_before_task:c?.taskId??null,p_before_index:c?.index??null};
    const page=safePage(await rpc('ai_gallery_list_v1',args,token,publishableKey),body.limit);
    if(!await authorize(ctx.owner))return reply('denied',403,origin);
    return reply('ok',200,origin,{state:'ok',...page});
   }
   if(!['materialize','read','remove'].includes(body?.action)||!exact(body,body.action==='remove'?['action','taskId','index','confirmed']:['action','taskId','index'])||!TASK.test(body.taskId||'')||!validIndex(body.index))return reply('invalid',400,origin);
   if(readOnly===true&&body.action!=='read')return reply('read_only',403,origin);
   if(body.action==='remove'&&body.confirmed!==true)return reply('consent_required',400,origin);
   const worker=createPrivateGalleryPreview({enabled:true,authorize,store:scopedStore(ctx),privateStorage:privateStorage(ctx),fetcher:sourceFetch});
   const scope={owner:ctx.owner,task:body.taskId,index:body.index};
   const result=body.action==='materialize'?await worker.materialize({...scope,claimId:crypto.randomUUID()}):body.action==='read'?await worker.readPrivate(scope):await worker.remove({...scope,confirmed:true});
   if(body.action==='read'&&result.state==='ok')return new Response(result.bytes,{status:200,headers:{...safeHeaders(origin),'Content-Type':result.mime}});
   const status=['ready','identical_ready','deleted','not_claimed'].includes(result.state)?200:result.state==='denied'?403:result.state==='not_found'?404:['review_required','pending_import','cleanup_required','deleting'].includes(result.state)?409:503;
   return reply(result.state,status,origin);
  }catch{return reply('unavailable',503,origin);}
 };
}
