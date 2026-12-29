// Candidate backend worker only. No live Storage call in tests.
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function exactPath(owner,chat,path){return typeof path==="string"&&path.length<=1024&&path.startsWith(owner+"/chat/"+chat+"/")&&path.split("/").every(p=>p&&p!=="."&&p!=="..");}
export function createDeleteStorageTransport({supabaseUrl,serviceKey,fetcher=fetch}){
 const u=new URL(supabaseUrl);if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/"||!serviceKey)throw Error("storage config");
 const base=u.origin+"/storage/v1/object/chat-attachments";const headers={authorization:"Bearer "+serviceKey,apikey:serviceKey};
 return {
  remove:async(path)=>{const r=await fetcher(base,{method:"DELETE",headers:{...headers,"content-type":"application/json"},body:JSON.stringify({prefixes:[path]}),redirect:"error",signal:AbortSignal.timeout(15000)});return r.ok;},
  absence:async(path)=>{const encoded=path.split("/").map(encodeURIComponent).join("/");const r=await fetcher(base+"/"+encoded,{method:"HEAD",headers,redirect:"error",signal:AbortSignal.timeout(10000)});return r.status===404?"absent":r.ok?"present":"unknown";}
 };
}
export function createDeleteStore({supabaseUrl,serviceKey,fetcher=fetch}){
 const u=new URL(supabaseUrl);if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/"||!serviceKey)throw Error("rpc config");
 async function rpc(name,body){const r=await fetcher(u.origin+"/rest/v1/rpc/"+name,{method:"POST",headers:{authorization:"Bearer "+serviceKey,apikey:serviceKey,"content-type":"application/json"},body:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(10000)});if(!r.ok)throw Error("receipt unavailable");const data=await r.json();if(!data||typeof data!=="object"||Array.isArray(data))throw Error("invalid receipt");return data;}
 return {plan:(owner,ticket)=>rpc("ai_shared_delete_plan_v2",{p_owner:owner,p_ticket:ticket}),ack:(owner,ticket,path)=>rpc("ai_shared_delete_ack_v2",{p_owner:owner,p_ticket:ticket,p_path:path,p_absent:true}),finalize:(owner,ticket)=>rpc("ai_shared_delete_finalize_v2",{p_owner:owner,p_ticket:ticket})};
}
export async function runDeleteTicket({owner,ticket,store,storage}){
 // Only server-side service caller reaches this; owner comes from verified user/session or persisted ticket, never arbitrary browser input.
 if(!uuid.test(owner)||!uuid.test(ticket))return {state:"invalid"};
 let plan;try{plan=await store.plan(owner,ticket);}catch{return {state:"deleting"};}
 if(plan.state==="deleted")return {state:"deleted",revision:plan.revision};
 if(plan.state!=="deleting"||!uuid.test(plan.chat_id)||!Array.isArray(plan.paths)||plan.paths.length>20)return {state:"conflict"};
 if(new Set(plan.paths.map(p=>p.path)).size!==plan.paths.length||plan.paths.some(p=>!exactPath(owner,plan.chat_id,p.path)||!["present","absent"].includes(p.state)))return {state:"conflict"};
 for(const row of plan.paths){
  if(row.state==="present"){try{await storage.remove(row.path);}catch{}}
  let evidence;try{evidence=await storage.absence(row.path);}catch{return {state:"deleting"};}
  // Exact HTTP 404 with the server credential, then independent database absence acknowledgement.
  if(evidence!=="absent")return {state:evidence==="present"&&row.state==="absent"?"conflict":"deleting"};
  let ack;try{ack=await store.ack(owner,ticket,row.path);}catch{return {state:"deleting"};}
  if(ack.state!=="gone"&&ack.state!=="deleted")return {state:"deleting"};
 }
 // A late object never becomes an implicit deletion target; DB finalizer refuses until exact reconciliation.
 if(plan.paths.length===20)return {state:"deleting"};
 try{return await store.finalize(owner,ticket);}catch{return {state:"deleting"};}
}
