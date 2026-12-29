// Private project-files worker, isolated candidate. No provider calls, no public URLs.
import { authenticatedUser, AuthError } from "../_shared/auth.mjs";
import { BUCKET,FILE_LIMIT,checkSignature,extractDocument,readBounded } from "../genapi/attachments.mjs";
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const hex=/^[0-9a-f]{64}$/;
const extensions={png:"image/png",jpg:"image/jpeg",webp:"image/webp",gif:"image/gif",pdf:"application/pdf",txt:"text/plain",csv:"text/csv",docx:"application/vnd.openxmlformats-officedocument.wordprocessingml.document",xlsx:"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",pptx:"application/vnd.openxmlformats-officedocument.presentationml.presentation"};
const id=value=>typeof value==="string"&&uuid.test(value);
const encPath=path=>path.split("/").map(encodeURIComponent).join("/");
const hash=async b=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",b)),v=>v.toString(16).padStart(2,"0")).join("");
const stable=(a,b)=>a.storageId===b.storageId&&a.storageVersion===b.storageVersion&&a.sha256===b.sha256&&a.objectKey===b.objectKey&&a.bytes===b.bytes&&a.mime===b.mime&&a.name===b.name;
const allowedStates=new Set(["prepared","claimed","verified","active","deleting","deleted","not_found","cleanup_pending","verification_pending","claim_conflict","request_conflict","denied","invalid"]);
const safeState=(value,fallback="verification_pending")=>allowedStates.has(value)?value:fallback;
function claimsOf(authorization,user){
 const part=authorization.split(".")[1];if(!part||part.length>8192)throw new AuthError(401,"Session invalid");
 let c;try{c=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(part.replace(/-/g,"+").replace(/_/g,"/")),v=>v.charCodeAt(0))));}catch{throw new AuthError(401,"Session invalid");}
 if(c.sub!==user.id||!id(c.session_id)||!["aal1","aal2"].includes(c.aal))throw new AuthError(401,"Session invalid");
 return {p_owner:user.id,p_session:c.session_id,p_aal:c.aal};
}
function binding(b,owner,project,file,{active=false,claim=null}={}){
 if(!b||b.fileId!==file||claim!==null&&b.claimId!==claim||typeof b.objectKey!=="string")throw new Error("binding");
 const prefix=owner+"/project/"+project+"/"+file+".";
 if(!b.objectKey.startsWith(prefix))throw new Error("binding");
 const ext=b.objectKey.slice(prefix.length);if(!Object.hasOwn(extensions,ext))throw new Error("binding");
 if(active||claim!==null&&b.mime!==undefined){
  if(typeof b.name!=="string"||!b.name.trim()||b.name.length>255||/[\x00-\x1f\x7f/\\]/.test(b.name)||extensions[ext]!==b.mime||!Number.isSafeInteger(b.bytes)||b.bytes<1||b.bytes>FILE_LIMIT)throw new Error("descriptor");
 }
 if(active&&(!id(b.storageId)||typeof b.storageVersion!=="string"||b.storageVersion.length<1||b.storageVersion.length>128||!hex.test(b.sha256)))throw new Error("proof");
 return ext;
}
async function jsonBounded(response,max=32768){
 const bytes=await readBounded(response,max);return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
}
const u32=(b,i)=>new DataView(b.buffer,b.byteOffset,b.byteLength).getUint32(i);
const u32le=(b,i)=>new DataView(b.buffer,b.byteOffset,b.byteLength).getUint32(i,true);
const ascii=(b,i,n)=>String.fromCharCode(...b.subarray(i,i+n));
const validDim=(w,h)=>w>0&&h>0&&w<=8192&&h<=8192&&w*h<=16777216;
function imageStructure(ext,b){
 if(ext==="png"){
  let i=8,head=false,data=false,end=false;while(i+12<=b.length){const n=u32(b,i),type=ascii(b,i+4,4);if(n>b.length-i-12)throw new Error("png length");
   if(!head){if(type!=="IHDR"||n!==13||!validDim(u32(b,i+8),u32(b,i+12)))throw new Error("png header");head=true;}
   if(type==="IDAT")data=true;if(type==="IEND"){if(n!==0||i+12!==b.length)throw new Error("png end");end=true;break;}i+=n+12;
  }if(!head||!data||!end)throw new Error("png structure");
 }else if(ext==="jpg"){
  if(b.length<12||b[b.length-2]!==255||b[b.length-1]!==217)throw new Error("jpeg end");
  let i=2,sof=false,scan=false;while(i+4<b.length){
   if(b[i++]!==255)throw new Error("jpeg marker");while(b[i]===255)i++;const m=b[i++];if(m===217)break;if(m===216||m===1||m>=208&&m<=215)throw new Error("jpeg marker");
   const len=b[i]*256+b[i+1];if(len<2||i+len>b.length)throw new Error("jpeg segment");if([192,193,194,195,197,198,199,201,202,203,205,206,207].includes(m)){if(len<8||!validDim(b[i+5]*256+b[i+6],b[i+3]*256+b[i+4]))throw new Error("jpeg dimensions");sof=true;}
   if(m===218){scan=true;break;}i+=len;
  }if(!sof||!scan)throw new Error("jpeg structure");
 }else if(ext==="webp"){
  if(b.length<20||u32le(b,4)+8!==b.length)throw new Error("webp length");let i=12,codec=false;
  while(i+8<=b.length){const type=ascii(b,i,4),n=u32le(b,i+4);if(n>b.length-i-8)throw new Error("webp chunk");if(["VP8 ","VP8L","ANMF"].includes(type))codec=true;if(type==="VP8X"){if(n!==10||!validDim(1+b[i+12]+256*b[i+13]+65536*b[i+14],1+b[i+15]+256*b[i+16]+65536*b[i+17]))throw new Error("webp dimensions");}i+=8+n+(n%2);}
  if(i!==b.length||!codec)throw new Error("webp structure");
 }else if(ext==="gif"){
  if(b.length<14||!validDim(b[6]+256*b[7],b[8]+256*b[9]))throw new Error("gif dimensions");let i=13+(b[10]&128?3*(1<<((b[10]&7)+1)):0),frames=0;
  const blocks=()=>{for(;;){if(i>=b.length)throw new Error("gif block");const n=b[i++];if(!n)return;if(i+n>b.length)throw new Error("gif data");i+=n;}};
  while(i<b.length){const tag=b[i++];if(tag===59){if(i!==b.length||frames===0)throw new Error("gif trailer");return;}
   if(tag===33){if(i>=b.length)throw new Error("gif extension");i++;blocks();continue;}
   if(tag!==44||i+9>b.length||++frames>100)throw new Error("gif frames");
   if(!validDim(b[i+4]+256*b[i+5],b[i+6]+256*b[i+7]))throw new Error("gif frame dimensions");
   const packed=b[i+8];i+=9+(packed&128?3*(1<<((packed&7)+1)):0);if(i>=b.length)throw new Error("gif data");i++;blocks();
  }throw new Error("gif trailer");
 }
}
export async function validateProjectBytes(b,ext,bytes,tools={}){
 const f={name:b.name,size:b.bytes,ext};checkSignature(f,bytes);
 if(b.mime.startsWith("image/"))imageStructure(ext,bytes);
 else {
  if(["txt","csv"].includes(ext)){let control=0;for(const x of bytes)if(x<32&&![9,10,13].includes(x))control++;if(control>0)throw new Error("binary text");}
  await extractDocument(f,bytes,tools);
 }
 return hash(bytes);
}
export function createProjectFilesHandler({env=name=>Deno.env.get(name),fetcher=fetch,attachmentTools={},verifyUser=authenticatedUser}={}){
 return async request=>{
  const origin=request.headers.get("origin")||"";
  const origins=(env("PROJECT_FILES_ALLOWED_ORIGINS")||"").split(",").map(x=>x.trim()).filter(Boolean);
  const headers={"cache-control":"private, no-store","x-content-type-options":"nosniff","vary":"Origin"};
  if(origin&&origins.includes(origin))headers["access-control-allow-origin"]=origin;
  const out=(state,status=200,extra={})=>Response.json({state,...extra},{status,headers});
  if(origin&&!origins.includes(origin))return out("denied",403);
  if(env("PROJECT_FILES_GATEWAY_ENABLED")!=="true")return out("denied",503);
  if(request.method==="OPTIONS")return new Response(null,{status:204,headers:{...headers,"access-control-allow-methods":"POST, GET, OPTIONS","access-control-allow-headers":"authorization, apikey, content-type","access-control-max-age":"300"}});
  let action,project,file,claim;
  try{
   const url=new URL(request.url);action=url.searchParams.get("action");project=url.searchParams.get("projectId");file=url.searchParams.get("fileId");claim=url.searchParams.get("operationId");
   const keys=[...url.searchParams.keys()];
   if(keys.length!==new Set(keys).size||keys.some(k=>!["action","projectId","fileId","operationId"].includes(k))||!id(project)||!id(file)||!["upload","download","cleanup"].includes(action))return out("invalid",400);
   if(action==="download"?(request.method!=="GET"||claim!==null):(request.method!=="POST"||!id(claim)))return out("invalid",400);
   const v=await verifyUser(request,env,fetcher,{allowUnlisted:true});const owner=v.user.id;if(!id(owner))return out("denied",403);
   const args=claimsOf(v.authorization,v.user),service=env("SUPABASE_SERVICE_ROLE_KEY");if(!service)return out("denied",503);
   const endpoint=new URL(v.supabaseUrl),local=env("PROJECT_FILES_LOCAL_FIXTURE")==="true"&&["127.0.0.1","localhost"].includes(endpoint.hostname)&&endpoint.port==="54321";
   if(endpoint.protocol!=="https:"&&!(local&&endpoint.protocol==="http:")||endpoint.username||endpoint.password||endpoint.pathname!=="/"||endpoint.search||endpoint.hash)return out("denied",503);
   const base=endpoint.origin,secretHeaders={authorization:"Bearer "+service,apikey:service};
   const rpc=async(name,p)=>{
    const r=await fetcher(base+"/rest/v1/rpc/ai_shared_project_file_"+name+"_v1",{method:"POST",headers:{...secretHeaders,"content-type":"application/json"},body:JSON.stringify({...args,...p}),redirect:"error",signal:AbortSignal.timeout(15000)});
    if(!r.ok){if([401,403].includes(r.status))throw new AuthError(403,"Denied");throw new Error("rpc");}const receipt=await jsonBounded(r);if(!receipt||typeof receipt!=="object"||Array.isArray(receipt))throw new Error("receipt");return receipt;
   };
   const get=path=>fetcher(base+"/storage/v1/object/authenticated/"+BUCKET+"/"+encPath(path),{headers:secretHeaders,redirect:"error",signal:AbortSignal.timeout(20000),cache:"no-store"});
   const presence=async path=>{
    const r=await get(path);if(r.ok){await r.body?.cancel();return "present";}
    if([400,404].includes(r.status)&&(r.headers.get("content-type")||"").toLowerCase().includes("application/json")){
     try{const j=await jsonBounded(r,4096);const error=typeof j.error==="string"?j.error.toLowerCase():"",message=typeof j.message==="string"?j.message.toLowerCase():"";if(j.code==="NoSuchKey"||String(j.statusCode)==="404"&&["not_found","not found","nosuchkey"].includes(error)&&["object not found","the specified key does not exist.","the specified key does not exist"].includes(message))return "absent";}catch{}
    }
    return "unknown";
   };
   const fileArgs={p_project:project,p_file:file},claimArgs={p_file:file,p_claim:claim};
   if(action==="upload"){
    let data;try{data=await readBounded(request,FILE_LIMIT);}catch{return out("invalid",400);}
    let b=await rpc("claim",{...fileArgs,p_claim:claim});if(b.state!=="claimed"||!b.objectKey)return out(safeState(b.state),409,{fileId:file});
    const ext=binding(b,owner,project,file,{claim});let digest;
    try{if(request.headers.get("content-type")!==b.mime)throw new Error("mime");digest=await validateProjectBytes(b,ext,data,attachmentTools);}
    catch{if(await presence(b.objectKey)==="absent")await rpc("fail_claim",{...claimArgs,p_terminal:true,p_api_absent:true,p_storage_id:null,p_storage_version:null}).catch(()=>{});return out("invalid",400,{fileId:file});}
    let upload;
    try{upload=await fetcher(base+"/storage/v1/object/"+BUCKET+"/"+encPath(b.objectKey),{method:"POST",headers:{...secretHeaders,"content-type":b.mime,"x-upsert":"false","cache-control":"no-store"},body:data,redirect:"error",signal:AbortSignal.timeout(20000)});}
    catch{return out("verification_pending",409,{fileId:file});}
    if(!upload.ok){await upload.body?.cancel();if([400,401,403,413,415,422].includes(upload.status)&&await presence(b.objectKey)==="absent")await rpc("fail_claim",{...claimArgs,p_terminal:true,p_api_absent:true,p_storage_id:null,p_storage_version:null}).catch(()=>{});return out("verification_pending",409,{fileId:file});}
    await upload.body?.cancel();
    const seen=await rpc("observe_upload",claimArgs);
    if(seen.state!=="observed"||seen.objectKey!==b.objectKey||seen.fileId!==file||!id(seen.storageId)||typeof seen.storageVersion!=="string")return out("verification_pending",409,{fileId:file});
    if(seen.bytes!==String(b.bytes)||seen.mime!==b.mime){await rpc("fail_claim",{...claimArgs,p_terminal:true,p_api_absent:false,p_storage_id:seen.storageId,p_storage_version:seen.storageVersion}).catch(()=>{});return out("verification_pending",409,{fileId:file});}
    const downloaded=await get(b.objectKey);if(!downloaded.ok)return out("verification_pending",409,{fileId:file});
    const actual=await readBounded(downloaded,FILE_LIMIT);if(actual.length!==b.bytes||await hash(actual)!==digest){await rpc("fail_claim",{...claimArgs,p_terminal:true,p_api_absent:false,p_storage_id:seen.storageId,p_storage_version:seen.storageVersion}).catch(()=>{});return out("verification_pending",409,{fileId:file});}
    const result=await rpc("verify",{...claimArgs,p_storage_id:seen.storageId,p_storage_version:seen.storageVersion,p_sha256:digest});return out(safeState(result.state),result.state==="verified"?200:409,{fileId:file});
   }
   if(action==="download"){
    let b=await rpc("read_binding",fileArgs);if(b.state!=="active")return out(safeState(b.state),404);
    binding(b,owner,project,file,{active:true});const r=await get(b.objectKey);if(!r.ok)return out("not_found",404);
    const bytes=await readBounded(r,FILE_LIMIT);if(bytes.length!==b.bytes||await hash(bytes)!==b.sha256)return out("verification_pending",409);
    const after=await rpc("read_binding",fileArgs);if(after.state!=="active"||!stable(b,after))return out("not_found",404);
    const filename=encodeURIComponent(b.name).replace(/['()*]/g,c=>"%"+c.charCodeAt(0).toString(16).toUpperCase());
    return new Response(bytes,{headers:{...headers,"content-type":b.mime,"content-disposition":"attachment; filename*=UTF-8''"+filename}});
   }
   let b=await rpc("cleanup_claim",{...fileArgs,p_claim:claim});
   const first=b.state==="claimed"&&!!b.objectKey;
   if(b.state==="deleted")return out("deleted",200,{fileId:file});
   if(!first)b=await rpc("cleanup_status",{...fileArgs,p_claim:claim});
   if(b.state==="deleted")return out("deleted",200,{fileId:file});
   if(!b.objectKey)return out(safeState(b.state,"cleanup_pending"),409,{fileId:file});
   binding(b,owner,project,file,{claim});
   let seen=await presence(b.objectKey);
   if(seen==="present"&&first){
    const current=await rpc("cleanup_status",{...fileArgs,p_claim:claim});
    if(current.objectKey!==b.objectKey||current.storageId!==b.storageId||current.storageVersion!==b.storageVersion||current.objectPresent!==true)return out("cleanup_pending",409,{fileId:file});
    try{const r=await fetcher(base+"/storage/v1/object/"+BUCKET,{method:"DELETE",headers:{...secretHeaders,"content-type":"application/json"},body:JSON.stringify({prefixes:[b.objectKey]}),redirect:"error",signal:AbortSignal.timeout(20000)});await r.body?.cancel();}catch{} // no retry, read-only absence check only
    seen=await presence(b.objectKey);
   }
   if(seen!=="absent")return out("cleanup_pending",409,{fileId:file});
   const result=await rpc("cleanup_finish",{...claimArgs,p_api_absent:true});
   return out(safeState(result.state,"cleanup_pending"),result.state==="deleted"?200:409,{fileId:file});
  }catch(e){if(e instanceof AuthError)return out("denied",e.status);return out(action==="cleanup"?"cleanup_pending":"verification_pending",409,file?{fileId:file}:{});}
 };
}
