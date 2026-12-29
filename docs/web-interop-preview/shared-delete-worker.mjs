// Candidate backend worker only. No live Storage call in tests.
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function exactPath(owner,chat,path,kind){if(typeof path!=="string"||path.length>1024||!path.startsWith(owner+"/"+kind+"/"+chat+"/")||!path.split("/").every(p=>p&&p!=="."&&p!==".."))return false;if(kind==="chat")return true;return path.split("/").length===4&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpe?g|webp|pdf|txt|csv|docx|xlsx|pptx)$/.test(path.split("/").at(-1));}
export function createDeleteStorageTransport({supabaseUrl,serviceKey,fetcher=fetch}){
 const u=new URL(supabaseUrl);if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/"||!serviceKey)throw Error("storage config");
 const base=u.origin+"/storage/v1/object/chat-attachments";const headers={authorization:"Bearer "+serviceKey,apikey:serviceKey};
 return {
  remove:async(path)=>{const r=await fetcher(base,{method:"DELETE",headers:{...headers,"content-type":"application/json"},body:JSON.stringify({prefixes:[path]}),redirect:"error",signal:AbortSignal.timeout(15000)});return r.ok;},
  absence:async(path)=>{
   const encoded=path.split("/").map(encodeURIComponent).join("/");
   const head=await fetcher(base+"/"+encoded,{method:"HEAD",headers,redirect:"error",signal:AbortSignal.timeout(10000)});
   if(head.ok)return "present";
   if(![400,404,405].includes(head.status))return "unknown";
   // Some Storage versions return HTTP 400 for absence on HEAD. Only an authenticated,
   // exact-object GET with a specific object-not-found error can corroborate DB absence.
   const r=await fetcher(u.origin+"/storage/v1/object/authenticated/chat-attachments/"+encoded,{method:"GET",headers,redirect:"error",signal:AbortSignal.timeout(10000),cache:"no-store"});
   if(r.ok){try{await r.body?.cancel();}catch{}return "present";}
   if(![400,404].includes(r.status)||!(r.headers.get("content-type")||"").toLowerCase().includes("application/json")||!r.body)return "unknown";
   const reader=r.body.getReader(),chunks=[];let size=0;
   try{for(;;){const x=await reader.read();if(x.done)break;size+=x.value.length;if(size>4096){await reader.cancel();return "unknown";}chunks.push(x.value);}}finally{reader.releaseLock();}
   try{const bytes=new Uint8Array(size);let offset=0;for(const x of chunks){bytes.set(x,offset);offset+=x.length;}
    const j=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
    if(j?.code==="NoSuchKey")return "absent";
    const error=typeof j?.error==="string"?j.error.toLowerCase():"",message=typeof j?.message==="string"?j.message.toLowerCase():"";
    if(String(j?.statusCode)==="404"&&["not_found","not found","nosuchkey"].includes(error)&&["object not found","the specified key does not exist.","the specified key does not exist"].includes(message))return "absent";
   }catch{}
   return "unknown";
  }
 };
}
export function createDeleteStore({supabaseUrl,serviceKey,fetcher=fetch,kind="chat"}){
 if(!["chat","multi"].includes(kind))throw Error("invalid cleanup scope");const prefix=kind==="chat"?"ai_shared_delete_":"multi_041_cleanup_";
 const u=new URL(supabaseUrl);if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/"||!serviceKey)throw Error("rpc config");
 async function rpc(name,body){const r=await fetcher(u.origin+"/rest/v1/rpc/"+name,{method:"POST",headers:{authorization:"Bearer "+serviceKey,apikey:serviceKey,"content-type":"application/json"},body:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(10000)});if(!r.ok)throw Error("receipt unavailable");const data=await r.json();if(!data||typeof data!=="object"||Array.isArray(data))throw Error("invalid receipt");return data;}
 return {plan:(owner,ticket)=>rpc(prefix+"plan_v2",{p_owner:owner,p_ticket:ticket}),ack:(owner,ticket,path)=>rpc(prefix+"ack_v2",{p_owner:owner,p_ticket:ticket,p_path:path,p_absent:true}),finalize:(owner,ticket)=>rpc(prefix+"finalize_v2",{p_owner:owner,p_ticket:ticket})};
}
export async function runDeleteTicket({owner,ticket,store,storage,kind="chat"}){
 if(!["chat","multi"].includes(kind))return {state:"invalid"};
 // Only server-side service caller reaches this; owner comes from verified user/session or persisted ticket, never arbitrary browser input.
 if(!uuid.test(owner)||!uuid.test(ticket))return {state:"invalid"};
 let plan;try{plan=await store.plan(owner,ticket);}catch{return {state:"deleting"};}
 if(plan.state==="deleted")return {state:"deleted",revision:plan.revision};
 if(plan.state==="research_pending")return {state:"research_pending"};
 if(plan.state!=="deleting"||!uuid.test(plan.chat_id)||!Array.isArray(plan.paths)||plan.paths.length>20)return {state:"conflict"};
 if(new Set(plan.paths.map(p=>p.path)).size!==plan.paths.length||plan.paths.some(p=>!exactPath(owner,plan.chat_id,p.path,kind)||!["present","absent"].includes(p.state)))return {state:"conflict"};
 for(const row of plan.paths){
  if(row.state==="present"){try{await storage.remove(row.path);}catch{}}
  let evidence;try{evidence=await storage.absence(row.path);}catch{return {state:"deleting"};}
  // Explicit authenticated object-not-found evidence, then independent database absence acknowledgement.
  if(evidence!=="absent")return {state:evidence==="present"&&row.state==="absent"?"conflict":"deleting"};
  let ack;try{ack=await store.ack(owner,ticket,row.path);}catch{return {state:"deleting"};}
  if(ack.state!=="gone"&&ack.state!=="deleted")return {state:"deleting"};
 }
 // A late object never becomes an implicit deletion target; DB finalizer refuses until exact reconciliation.
 if(plan.paths.length===20)return {state:"deleting"};
 try{return await store.finalize(owner,ticket);}catch{return {state:"deleting"};}
}
