// Project-file copy endpoint. No client file bytes or provider dispatch.
import {authenticatedUser,AuthError} from "../_shared/auth.mjs";
import {FILE_LIMIT,BUCKET,readBounded,checkSignature} from "../genapi/attachments.mjs";
import {runSharedUpload} from "../_shared/project-copy-upload-runtime.mjs";
const id=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const sha=/^[0-9a-f]{64}$/;
const validId=x=>typeof x==="string"&&id.test(x);
const exact=(x,k)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===k.length&&k.every(a=>Object.hasOwn(x,a));
const enc=p=>p.split("/").map(encodeURIComponent).join("/");
const hash=async b=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",b)),v=>v.toString(16).padStart(2,"0")).join("");
function context(authorization,owner){
 try{const part=authorization.split(".")[1],j=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(part.replace(/-/g,"+").replace(/_/g,"/")),c=>c.charCodeAt(0))));
  if(j.sub!==owner||j.role!=="authenticated"||j.client_id!=null||!validId(j.session_id)||!["aal1","aal2"].includes(j.aal)||!Number.isFinite(j.exp)||j.exp<=Date.now()/1000)throw Error();
  return {p_owner:owner,p_session:j.session_id,p_aal:j.aal};
 }catch{throw new AuthError(403,"Session invalid");}
}
async function boundedJson(r,n=32768){const bytes=await readBounded(r,n);return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));}
function validateSource(s,d,owner,p,f,rev){
 if(!s||s.state!=="active"||s.projectId!==p||s.fileId!==f||s.revision!==rev||!validId(s.storageId)||typeof s.storageVersion!=="string"||!s.storageVersion||typeof s.objectKey!=="string"||!s.objectKey.startsWith(owner+"/project/"+p+"/"+f+".")||s.objectKey.split("/").length!==4||!/^\.(png|jpg|webp|pdf|txt|csv|docx|xlsx|pptx)$/.test(s.objectKey.slice((owner+"/project/"+p+"/"+f).length))||!sha.test(s.sha256)||!Number.isSafeInteger(s.bytes)||s.bytes<1||s.bytes>FILE_LIMIT||s.name!==d.name||s.mime!==d.mime||s.bytes!==d.size||s.sha256!==d.sha256)throw Error("source proof");
}
function sameSource(a,b){return ["fileId","projectId","revision","objectKey","storageId","storageVersion","sha256","bytes","mime","name"].every(k=>a[k]===b[k]);}
const states=new Set(["received","unknown","reserved","admitted","conflict","request_conflict","reference_conflict","denied","invalid","not_found","consent_required","unsupported_format","capacity","not_verified","unavailable","invalid_file"]);
const sanitize=s=>states.has(s)?s:"unknown";
export function createProjectFileCopyHandler({env=name=>Deno.env.get(name),fetcher=fetch,verifyUser=authenticatedUser}={}){
 return async request=>{
  const origin=request.headers.get("origin")||"",origins=(env("PROJECT_FILES_ALLOWED_ORIGINS")||"").split(",").map(x=>x.trim()).filter(Boolean),headers={"cache-control":"private, no-store","x-content-type-options":"nosniff","vary":"Origin"};
  if(origin&&origins.includes(origin))headers["access-control-allow-origin"]=origin;
  const out=(state,status=200,extra={})=>Response.json({state,...extra},{status,headers});
  if(origin&&!origins.includes(origin))return out("denied",403);
  if(env("PROJECT_FILE_COPY_GATEWAY_ENABLED")!=="true")return out("denied",503);
  if(request.method==="OPTIONS")return new Response(null,{status:204,headers:{...headers,"access-control-allow-methods":"POST, OPTIONS","access-control-allow-headers":"authorization, apikey, content-type","access-control-max-age":"300"}});
  if(request.method!=="POST"||request.headers.get("content-type")!=="application/json")return out("invalid",400);
  let input;
  try{input=await boundedJson(request,4096);if(!exact(input,["kind","batchId","itemId","projectId","fileId","workspaceRevision","confirmed"])||!["chat","multi"].includes(input.kind)||![input.batchId,input.itemId,input.projectId,input.fileId].every(validId)||!Number.isSafeInteger(input.workspaceRevision)||input.workspaceRevision<0)return out("invalid",400);
   if(input.confirmed!==true)return out("consent_required",400);
   const v=await verifyUser(request,env,fetcher,{allowUnlisted:true}),owner=v.user.id;if(!validId(owner))return out("denied",403);
   const scope=context(v.authorization,owner),key=env("SUPABASE_SERVICE_ROLE_KEY");if(!key)return out("denied",503);
   const u=new URL(v.supabaseUrl),local=env("PROJECT_FILES_LOCAL_FIXTURE")==="true"&&["127.0.0.1","localhost"].includes(u.hostname)&&u.port==="54321";
   if(u.protocol!=="https:"&&!(local&&u.protocol==="http:")||u.username||u.password||u.pathname!=="/"||u.search||u.hash)return out("denied",503);
   const base=u.origin,secret={authorization:"Bearer "+key,apikey:key};
   const identity={p_kind:input.kind,p_batch:input.batchId,p_item:input.itemId};
   const rpc=async(name,args={})=>{const r=await fetcher(base+"/rest/v1/rpc/ai_shared_project_file_copy_"+name+"_v1",{method:"POST",headers:{...secret,"content-type":"application/json"},body:JSON.stringify({...scope,...identity,...args}),redirect:"error",signal:AbortSignal.timeout(15000)});if(!r.ok){if([401,403].includes(r.status))throw new AuthError(403,"Denied");throw Error("receipt unavailable");}const j=await boundedJson(r);if(!j||typeof j!=="object"||Array.isArray(j))throw Error("receipt");return j;};
   const reserved=await rpc("reserve",{p_project:input.projectId,p_file:input.fileId,p_revision:input.workspaceRevision,p_confirmed:true});
   const publicIds={batch:input.batchId,item:input.itemId,fileId:input.fileId};
   if(!["reserved","admitted","received"].includes(reserved.state))return out(sanitize(reserved.state),409,publicIds);
   let ins=await rpc("inspect"),bytes=null;
   if(ins.state==="reserved"){
    validateSource(ins.source,ins.destination,owner,input.projectId,input.fileId,input.workspaceRevision);
    const r=await fetcher(base+"/storage/v1/object/authenticated/"+BUCKET+"/"+enc(ins.source.objectKey),{headers:secret,redirect:"error",cache:"no-store",signal:AbortSignal.timeout(20000)});
    if(!r.ok)return out("conflict",409,publicIds);bytes=await readBounded(r,FILE_LIMIT);if(bytes.length!==ins.source.bytes||await hash(bytes)!==ins.source.sha256)return out("not_verified",409,publicIds);
    const later=await rpc("inspect");if(later.state!=="reserved"||!sameSource(ins.source,later.source)||JSON.stringify(ins.destination)!==JSON.stringify(later.destination))return out("conflict",409,publicIds);ins=later;
   }else if(!["admitted","received"].includes(ins.state))return out(sanitize(ins.state),409,publicIds);
   const store={
    inspect:async()=>{const r=await rpc("inspect");return ["reserved","admitted","received"].includes(r.state)?r.destination:{state:"conflict"};},
    claim:async()=>rpc("claim"),
    ack:async(_owner,_batch,_item,claim,outcome,digest)=>rpc("ack",{p_claim:claim,p_outcome:outcome,p_sha:digest??null}),
   };
   const storage={
    put:async(path,mime,data)=>{const r=await fetcher(base+"/storage/v1/object/"+BUCKET+"/"+enc(path),{method:"POST",headers:{...secret,"content-type":mime,"x-upsert":"false","cache-control":"no-store"},body:data,redirect:"error",signal:AbortSignal.timeout(30000)});await r.body?.cancel();return r.ok;},
    read:async(path)=>{const r=await fetcher(base+"/storage/v1/object/authenticated/"+BUCKET+"/"+enc(path),{headers:secret,redirect:"error",cache:"no-store",signal:AbortSignal.timeout(20000)});if(!r.ok)return null;return readBounded(r,FILE_LIMIT);},
   };
   const result=await runSharedUpload({owner,session:scope.p_session,aal:scope.p_aal,batch:input.batchId,item:input.itemId,bytes,store,storage,validateSignature:checkSignature,kind:input.kind});
   return out(sanitize(result.state),result.state==="received"?200:409,publicIds);
  }catch(e){if(e instanceof AuthError)return out("denied",e.status);return out("unknown",409);}
 };
}
