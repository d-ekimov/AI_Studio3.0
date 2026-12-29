// Isolated candidate, no provider generation, no client-supplied media URLs or storage paths.
import {authenticatedUser,AuthError} from "../_shared/auth.mjs";
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const TASK=/^[0-9a-f]{32}$/,SHA=/^[0-9a-f]{64}$/;
const BUCKET="ai-studio-private-gallery";
const LIMIT={image:10485760,video:48000000,audio:20971520};
const FORMATS={"image/png":["image","png"],"image/jpeg":["image","jpg"],"image/webp":["image","webp"],"video/mp4":["video","mp4"],"audio/mpeg":["audio","mp3"]};
const exact=(x,k)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===k.length&&k.every(a=>Object.hasOwn(x,a));
const indexed=x=>Number.isInteger(x)&&x>=0&&x<=7;
const encode=p=>p.split("/").map(encodeURIComponent).join("/");
const mime=r=>(r.headers.get("content-type")||"").split(";")[0].trim().toLowerCase();
const has=(x,key)=>Object.hasOwn(x,key);
const ascii=(b,i,n)=>String.fromCharCode(...b.subarray(i,i+n));
const hash=async b=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",b)),v=>v.toString(16).padStart(2,"0")).join("");
const textHash=s=>hash(new TextEncoder().encode(s));
const getState=x=>["ready","identical_ready","deleted","not_claimed","pending_import","cleanup_required","deleting","review_required"].includes(x)?x:"review_required";
function session(authorization,owner){
 try{
  const part=authorization.split(".")[1];if(!part||part.length>8192)throw Error();
  const c=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(part.replace(/-/g,"+").replace(/_/g,"/")),v=>v.charCodeAt(0))));
  if(c.sub!==owner||!UUID.test(owner)||c.role!=="authenticated"||c.client_id!=null||!UUID.test(c.session_id)||!["aal1","aal2"].includes(c.aal)||!Number.isFinite(c.exp)||c.exp<=Date.now()/1000)throw Error();
  return {p_user:owner,p_session:c.session_id,p_aal:c.aal};
 }catch{throw new AuthError(403,"Denied");}
}
async function bytesBounded(r,limit,{media=false}={}){
 const length=r.headers.get("content-length"),coding=(r.headers.get("content-encoding")||"identity").trim().toLowerCase(),encoded=["gzip","br","deflate"].includes(coding);
 if(!encoded&&coding!=="identity"||length!==null&&(!/^\d{1,10}$/.test(length)||+length>limit+(encoded?65536:0))||!r.body)throw Error("bounded body");
 const reader=r.body.getReader(),chunks=[];let total=0;
 try{for(;;){const {done,value}=await reader.read();if(done)break;total+=value.length;if(total>limit)throw Error("bounded body");chunks.push(value);}}
 catch(e){await reader.cancel().catch(()=>{});throw e;}finally{reader.releaseLock();}
 if(!encoded&&length!==null&&total!==+length||media&&total<12)throw Error("body length");
 const result=new Uint8Array(total);let i=0;for(const c of chunks){result.set(c,i);i+=c.length;}return result;
}
async function jsonBounded(r,limit=32768){return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(await bytesBounded(r,limit)));}
export function sourceURL(value){
 if(typeof value!=="string"||value.length>8192||/[\s\\]/.test(value))throw Error("source");
 const url=new URL(value);if(url.protocol!=="https:"||!["api.gen-api.ru","gen-api.storage.yandexcloud.net"].includes(url.hostname)||url.username||url.password||url.port||url.hash||url.pathname==="/")throw Error("source");
 return url;
}
export function signature(type,b){
 if(b.length<12)return false;
 const u32=(i,little=false)=>new DataView(b.buffer,b.byteOffset,b.byteLength).getUint32(i,little);
 if(type==="image/png"){
  if(b.length<45||![137,80,78,71,13,10,26,10].every((v,i)=>b[i]===v))return false;
  let i=8,header=false,data=false;while(i+12<=b.length){const n=u32(i),t=ascii(b,i+4,4);if(n>b.length-i-12)return false;
   if(!header){if(t!=="IHDR"||n!==13||!u32(i+8)||!u32(i+12)||u32(i+8)*u32(i+12)>67108864)return false;header=true;}
   if(t==="IDAT")data=true;if(t==="IEND")return n===0&&i+12===b.length&&data;i+=12+n;
  }return false;
 }
 if(type==="image/jpeg")return b[0]===255&&b[1]===216&&b[2]===255&&b.at(-2)===255&&b.at(-1)===217;
 if(type==="image/webp")return ascii(b,0,4)==="RIFF"&&ascii(b,8,4)==="WEBP"&&u32(4,true)+8===b.length;
 if(type==="video/mp4"){
  // A bounded ISO BMFF top-level box walk: reject arbitrary payload with a forged ftyp prefix.
  let p=0,ft=false,mdat=false,moov=false;while(p+8<=b.length){let n=u32(p),t=ascii(b,p+4,4);if(n===1){if(p+16>b.length||u32(p+8)!==0)return false;n=u32(p+12);if(n<16)return false;}else if(n===0)n=b.length-p;
   if(n<8||n>b.length-p)return false;if(p===0){if(t!=="ftyp"||n<16)return false;ft=true;}if(t==="mdat")mdat=true;if(t==="moov")moov=true;p+=n;
  }return p===b.length&&ft&&mdat&&moov;
 }
 if(type==="audio/mpeg"){let off=0;if(ascii(b,0,3)==="ID3"){if(b.length<14||b[6]>127||b[7]>127||b[8]>127||b[9]>127)return false;off=10+(b[6]<<21)+(b[7]<<14)+(b[8]<<7)+b[9];if(b[5]&16)off+=10;}
  return off+4<=b.length&&b[off]===255&&(b[off+1]&224)===224&&(b[off+1]&6)!==0&&(b[off+1]&24)!==8&&(b[off+2]&240)!==240&&(b[off+2]&12)!==12;
 }return false;
}
function descriptor(b,owner,task,index,{identity=false}={}){
 if(!b||!has(FORMATS,b.mime)||FORMATS[b.mime][0]!==b.kind||!Number.isSafeInteger(b.bytes)||b.bytes<12||b.bytes>LIMIT[b.kind]||!SHA.test(b.sha)||b.objectKey!==owner+"/"+task+"/"+index+"/"+b.sha+"."+FORMATS[b.mime][1])throw Error("descriptor");
 if(identity&&(!UUID.test(b.storageId)||typeof b.storageVersion!=="string"||b.storageVersion.length<1||b.storageVersion.length>128))throw Error("storage identity");
 return b;
}
const same=(a,b)=>a&&b&&["objectKey","sha","bytes","mime","kind","storageId","storageVersion"].every(k=>a[k]===b[k]);
async function exactNotFound(r){
 if(![400,404].includes(r.status)||mime(r)!=="application/json")return false;
 try{const j=await jsonBounded(r,4096);if(j?.code==="NoSuchKey")return true;
  return String(j?.statusCode)==="404"&&["not_found","not found","nosuchkey"].includes(String(j?.error).toLowerCase())&&["object not found","the specified key does not exist.","the specified key does not exist"].includes(String(j?.message).toLowerCase());
 }catch{return false;}
}
export function createGallerySyncHandler({env=name=>Deno.env.get(name),fetcher=fetch}={}){
 // No injectable user verifier. Tests use actual disposable Auth and intercept only synthetic media source.
 return async request=>{
  const origin=request.headers.get("origin")||"",origins=(env("GALLERY_SYNC_ALLOWED_ORIGINS")||"").split(",").map(x=>x.trim()).filter(Boolean);
  const headers={"cache-control":"private, no-store","x-content-type-options":"nosniff","vary":"Origin"};
  if(origin&&origins.includes(origin))headers["access-control-allow-origin"]=origin;
  const out=(state,status=200)=>Response.json({state},{status,headers});
  const result=s=>out(getState(s),["ready","identical_ready","deleted","not_claimed"].includes(s)?200:409);
  if(origin&&!origins.includes(origin))return out("denied",403);
  if(env("GALLERY_SYNC_GATEWAY_ENABLED")!=="true")return out("denied",503);
  if(request.method==="OPTIONS")return new Response(null,{status:204,headers:{...headers,"access-control-allow-methods":"POST, OPTIONS","access-control-allow-headers":"authorization, apikey, content-type, cache-control","access-control-max-age":"300"}});
  if(request.method!=="POST"||mime(request)!=="application/json")return out("invalid",400);
  let input;
  try{input=await jsonBounded(request,4096);}catch{return out("invalid",400);}
  if(!["read","materialize","remove"].includes(input?.action)||!exact(input,input.action==="remove"?["action","taskId","index","confirmed"]:["action","taskId","index"])||!TASK.test(input.taskId)||!indexed(input.index)||input.action==="remove"&&input.confirmed!==true)return out("invalid",400);
  try{
   const uri=new URL(env("SUPABASE_URL")||""),local=env("GALLERY_SYNC_LOCAL_FIXTURE")==="true"&&["127.0.0.1","localhost"].includes(uri.hostname)&&uri.port==="54321";
   if(uri.protocol!=="https:"&&!(local&&uri.protocol==="http:")||uri.username||uri.password||uri.pathname!=="/"||uri.search||uri.hash)return out("denied",503);
   const v=await authenticatedUser(request,env,fetcher,{allowUnlisted:true}),owner=v.user.id,scope=session(v.authorization,owner),key=env("SUPABASE_SERVICE_ROLE_KEY");
   if(!key)return out("denied",503);
   const base=uri.origin,secret={authorization:"Bearer "+key,apikey:key},task=input.taskId,index=input.index,args={...scope,p_task:task,p_index:index};
   const rpc=async(name,extra={},user=false)=>{
    const r=await fetcher(base+"/rest/v1/rpc/"+name,{method:"POST",headers:{...(user?{authorization:v.authorization,apikey:v.supabaseKey}:secret),"content-type":"application/json"},body:JSON.stringify(user?extra:{...args,...extra}),redirect:"error",cache:"no-store",signal:AbortSignal.timeout(15000)});
    if(!r.ok){if([401,403].includes(r.status))throw new AuthError(403,"Denied");throw Error("RPC unavailable");}return jsonBounded(r);
   };
   const cap=await rpc("ai_gallery_sync_capability_v2",{p_expected:owner},true);
   if(cap?.version!==2||cap.enabled!==true||input.action!=="read"&&cap.writeEnabled!==true)return out("denied",403);
   const readObject=path=>fetcher(base+"/storage/v1/object/authenticated/"+BUCKET+"/"+encode(path),{headers:secret,redirect:"error",cache:"no-store",signal:AbortSignal.timeout(25000)});
   const verifiedBytes=async b=>{const r=await readObject(b.objectKey);if(!r.ok||mime(r)!==b.mime)throw Error("Storage read unavailable");
    const raw=await bytesBounded(r,b.bytes,{media:true});if(raw.length!==b.bytes||!signature(b.mime,raw)||await hash(raw)!==b.sha)throw Error("Storage hash mismatch");return raw;};
   const intentArgs=b=>({p_claim:b.claimId,p_source_hash:b.sourceHash,p_key:b.objectKey,p_sha:b.sha,p_bytes:b.bytes,p_mime:b.mime});
   const reconcile=async ins=>{
    if(ins?.state==="ready")return "identical_ready";
    if(ins?.state==="deleted")return "deleted";
    if(!ins?.intent)return ins?.state==="review_required"?"review_required":ins?.state==="deleting"?"deleting":"pending_import";
    const b=descriptor(ins.intent,owner,task,index);if(!UUID.test(b.claimId)||!SHA.test(b.sourceHash))throw Error("intent invalid");
    try{await verifiedBytes(b);}catch{return ins.state==="deleting"?"cleanup_required":"pending_import";}
    return rpc("ai_gallery_worker_finish_import_v2",intentArgs(b));
   };
   if(input.action==="read"){
    const b=await rpc("ai_gallery_worker_read_v3");if(!b)return out("not_found",404);
    descriptor(b,owner,task,index,{identity:true});const raw=await verifiedBytes(b),again=await rpc("ai_gallery_worker_read_v3");
    if(!same(b,again))return out("denied",403);
    return new Response(raw,{status:200,headers:{...headers,"content-type":b.mime,"content-length":String(raw.length),"content-disposition":"attachment; filename=\"ravdic-"+task+"-"+index+"."+FORMATS[b.mime][1]+"\""}});
   }
   if(input.action==="materialize"){
    const claim=crypto.randomUUID(),start=await rpc("ai_gallery_worker_begin_v2",{p_claim:claim});
    if(start?.claimed!==true)return result(await reconcile(await rpc("ai_gallery_worker_inspect_import_v2")));
    let b,raw;try{
     if(start.claimId!==claim||!has(LIMIT,start.kind)||!SHA.test(start.sourceHash)||await textHash(start.sourceUrl)!==start.sourceHash)throw Error("claim");
     const url=sourceURL(start.sourceUrl);
     const r=await fetcher(url.href,{method:"GET",redirect:"error",credentials:"omit",cache:"no-store",signal:AbortSignal.timeout(25000)});
     const type=mime(r);if(!r.ok||!has(FORMATS,type)||FORMATS[type][0]!==start.kind)throw Error("source");
     raw=await bytesBounded(r,LIMIT[start.kind],{media:true});if(!signature(type,raw))throw Error("source format");
     const sha=await hash(raw);b={claimId:claim,sourceHash:start.sourceHash,kind:start.kind,sha,bytes:raw.length,mime:type,objectKey:owner+"/"+task+"/"+index+"/"+sha+"."+FORMATS[type][1]};
    }catch{try{await rpc("ai_gallery_worker_abandon_v2",{p_claim:claim});}catch{}return result("review_required");}
    const prepared=await rpc("ai_gallery_worker_prepare_v2",intentArgs(b));
    if(prepared?.upload!==true)return result(await reconcile(await rpc("ai_gallery_worker_inspect_import_v2")));
    // Exactly one create-only request. A lost response is reconciled by reading exact bytes, never by re-upload.
    try{const r=await fetcher(base+"/storage/v1/object/"+BUCKET+"/"+encode(b.objectKey),{method:"POST",headers:{...secret,"content-type":b.mime,"x-upsert":"false"},body:raw,redirect:"error",signal:AbortSignal.timeout(25000)});await r.body?.cancel().catch(()=>{});}catch{}
    raw=null;return result(await reconcile(await rpc("ai_gallery_worker_inspect_import_v2")));
   }
   // Explicit user confirmation. Reconcile already-uploaded bytes if an import response was lost,
   // then claim deletion. A concurrent still-in-flight import remains blocked, not guessed absent.
   const ins=await rpc("ai_gallery_worker_inspect_import_v2");if(ins?.intent)await reconcile(ins);
   const b=await rpc("ai_gallery_worker_claim_delete_v2",{p_confirmed:true,p_claim:crypto.randomUUID()});
   if(b?.state==="deleted")return result("deleted");
   if(b?.state!=="deleting"||!UUID.test(b.cleanupClaim))return result(b?.state==="review_required"?"review_required":"cleanup_required");
   if(b.pendingImport!==false)return result("cleanup_required");
   if(b.objectKey!==null){
    const prefix=owner+"/"+task+"/"+index+"/";if(typeof b.objectKey!=="string"||!b.objectKey.startsWith(prefix)||!/^([0-9a-f]{64})\.(png|jpg|webp|mp4|mp3)$/.test(b.objectKey.slice(prefix.length))||!UUID.test(b.storageId)||typeof b.storageVersion!=="string"||!b.storageVersion)return result("review_required");
    if(b.deleteAllowed===true&&b.objectPresent===true){try{const r=await fetcher(base+"/storage/v1/object/"+BUCKET,{method:"DELETE",headers:{...secret,"content-type":"application/json"},body:JSON.stringify({prefixes:[b.objectKey]}),redirect:"error",signal:AbortSignal.timeout(20000)});await r.body?.cancel().catch(()=>{});}catch{}}
    const r=await readObject(b.objectKey);if(r.ok){await r.body?.cancel().catch(()=>{});return result("cleanup_required");}
    if(!await exactNotFound(r))return result("cleanup_required");
   }else if(b.storageId!==null||b.storageVersion!==null||b.objectPresent!==false)return result("review_required");
   const done=await rpc("ai_gallery_worker_finish_delete_v2",{p_key:b.objectKey,p_storage_id:b.storageId,p_storage_version:b.storageVersion,p_claim:b.cleanupClaim,p_confirm_absent:true});
   if(done===true)return result("deleted");
   const after=await rpc("ai_gallery_worker_inspect_import_v2");return result(after?.state==="deleted"?"deleted":"cleanup_required");
  }catch(e){if(e instanceof AuthError)return out("denied",e.status===401?401:403);return out("review_required",409);}
 };
}
