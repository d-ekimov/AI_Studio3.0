// Candidate exact upload worker and bounded authenticated handler. No live calls in tests.
import {verifiedSessionContext} from "./shared-canonical-text-gate.mjs";
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i,hash=/^[0-9a-f]{64}$/;
const max=10*1024*1024;
const sha=async bytes=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",bytes)),x=>x.toString(16).padStart(2,"0")).join("");
function target(owner,item,d,kind){return ["chat","multi"].includes(kind)&&d&&uuid.test(d.chat)&&typeof d.path==="string"&&d.path.startsWith(owner+"/"+kind+"/"+d.chat+"/"+item+".")&&d.path.split("/").length===4&&d.path.split("/").at(-1)===item+"."+d.path.split(".").at(-1)&&/\.(png|jpe?g|webp|pdf|txt|csv|docx|xlsx|pptx)$/.test(d.path)&&typeof d.mime==="string"&&Number.isSafeInteger(d.size)&&d.size>0&&d.size<=max&&hash.test(d.sha256);}
async function boundedBody(response,limit=max){const declared=response.headers.get("content-length");if(declared!==null&&(!/^\d+$/.test(declared)||Number(declared)>limit))throw Error("size");if(!response.body)return new Uint8Array();const reader=response.body.getReader(),chunks=[];let n=0;try{for(;;){const r=await reader.read();if(r.done)break;n+=r.value.length;if(n>limit){await reader.cancel();throw Error("size");}chunks.push(r.value);}}finally{reader.releaseLock();}const data=new Uint8Array(n);let off=0;for(const c of chunks){data.set(c,off);off+=c.length;}return data;}
function serviceOrigin(url,key){const u=new URL(url);if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/"||!key)throw Error("service configuration");return u.origin;}
export function createUploadStore({supabaseUrl,serviceKey,fetcher=fetch,kind="chat"}){
 if(!["chat","multi"].includes(kind))throw Error("invalid upload scope");const prefix=kind==="chat"?"ai_shared_upload_":"multi_041_upload_";
 const base=serviceOrigin(supabaseUrl,serviceKey);
 async function rpc(name,params){const r=await fetcher(base+"/rest/v1/rpc/"+name,{method:"POST",headers:{authorization:"Bearer "+serviceKey,apikey:serviceKey,"content-type":"application/json"},body:JSON.stringify(params),redirect:"error",signal:AbortSignal.timeout(10000)});if(!r.ok)throw Error("upload receipt unavailable");const data=await r.json();if(!data||typeof data!=="object"||Array.isArray(data))throw Error("invalid receipt");return data;}
 const args=(o,s,a,b,i)=>({p_owner:o,p_session:s,p_aal:a,p_batch:b,p_item:i});
 return {inspect:(o,s,a,b,i)=>rpc(prefix+"inspect_v2",args(o,s,a,b,i)),claim:(o,s,a,b,i)=>rpc(prefix+"claim_v2",args(o,s,a,b,i)),ack:(o,b,i,c,outcome,digest=null)=>rpc(prefix+"ack_v2",{p_owner:o,p_batch:b,p_item:i,p_claim:c,p_outcome:outcome,p_sha:digest})};
}
export function createUploadStorage({supabaseUrl,serviceKey,fetcher=fetch}){
 const base=serviceOrigin(supabaseUrl,serviceKey)+"/storage/v1/object/",headers={authorization:"Bearer "+serviceKey,apikey:serviceKey};
 const path=p=>p.split("/").map(encodeURIComponent).join("/");
 return {
  put:async(p,mime,bytes)=>{const r=await fetcher(base+"chat-attachments/"+path(p),{method:"POST",headers:{...headers,"content-type":mime,"x-upsert":"false"},body:bytes,redirect:"error",signal:AbortSignal.timeout(30000)});return r.ok;},
  read:async(p)=>{const r=await fetcher(base+"authenticated/chat-attachments/"+path(p),{headers,redirect:"error",signal:AbortSignal.timeout(20000),cache:"no-store"});if(r.status===404)return null;if(!r.ok)throw Error("storage read failed");return boundedBody(r);}
 };
}
export async function runSharedUpload({owner,session,aal,batch,item,bytes,store,storage,validateSignature,kind="chat"}){
 if(!["chat","multi"].includes(kind))return {state:"invalid"};
 if(!uuid.test(owner)||!uuid.test(session)||!uuid.test(batch)||!uuid.test(item)||!["aal1","aal2"].includes(aal))return {state:"invalid"};
 let d;try{d=await store.inspect(owner,session,aal,batch,item);}catch{return {state:"unavailable"};}
 if(d.state==="received")return {state:"received"};if(!["pending","claimed","unknown"].includes(d.state)||!target(owner,item,d,kind))return {state:"conflict"};
 let claim=d.claim;
 if(d.state==="pending"){
  if(!(bytes instanceof Uint8Array)||bytes.length!==d.size||await sha(bytes)!==d.sha256)return {state:"invalid_file"};
  try{validateSignature({name:d.name,size:d.size,ext:d.path.split(".").at(-1)},bytes);}catch{return {state:"invalid_file"};}
  let c;try{c=await store.claim(owner,session,aal,batch,item);}catch{return {state:"unknown"};}
  if(c.state!=="admitted"||!uuid.test(c.claim))return {state:"unknown"};claim=c.claim;
  if(!target(owner,item,c,kind)||c.path!==d.path||c.sha256!==d.sha256||c.size!==d.size||c.mime!==d.mime){try{await store.ack(owner,batch,item,claim,"not_sent");}catch{}return {state:"conflict"};}
  try{await storage.put(d.path,d.mime,bytes);}catch{} // no second upload, even if acknowledgement lost
 }
 if(!uuid.test(claim))return {state:"unknown"};
 try{
  const verified=await storage.read(d.path);
  if(verified instanceof Uint8Array&&verified.length===d.size&&await sha(verified)===d.sha256){const r=await store.ack(owner,batch,item,claim,"received",d.sha256);return {state:r.state==="received"?"received":"unknown"};}
 }catch{}
 try{await store.ack(owner,batch,item,claim,"unknown");}catch{}return {state:"unknown"};
}
export function createSharedUploadHandler({authenticate,storeFor,storageFor,validateSignature,allowedOrigins=[],kind="chat"}){
 if(!["chat","multi"].includes(kind))throw Error("invalid upload scope");
 return async request=>{
  const origin=request.headers.get("origin"),headers={"Content-Type":"application/json","Cache-Control":"no-store",Vary:"Origin"};
  if(origin&&allowedOrigins.includes(origin)){headers["Access-Control-Allow-Origin"]=origin;headers["Access-Control-Allow-Methods"]="POST, OPTIONS";headers["Access-Control-Allow-Headers"]="authorization, apikey, content-type, x-ravdic-upload-batch, x-ravdic-upload-item";}
  const json=(status,data)=>new Response(JSON.stringify(data),{status,headers});
  if(origin&&!allowedOrigins.includes(origin))return json(403,{state:"denied"});
  if(request.method==="OPTIONS")return new Response(null,{status:204,headers});if(request.method!=="POST")return json(405,{state:"invalid"});
  try{const signed=await authenticate(request),owner=signed.user.id,{session,aal}=verifiedSessionContext(signed.authorization,owner);
   const batch=request.headers.get("x-ravdic-upload-batch"),item=request.headers.get("x-ravdic-upload-item");
   if(!uuid.test(batch)||!uuid.test(item)||request.headers.get("content-type")!=="application/octet-stream")return json(400,{state:"invalid"});
   const bytes=await boundedBody(request);return json(200,await runSharedUpload({owner,session,aal,batch,item,bytes,store:storeFor(signed),storage:storageFor(signed),validateSignature,kind}));
  }catch{return json(403,{state:"unavailable"});}
 };
}
