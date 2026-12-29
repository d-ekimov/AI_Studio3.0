import {runDeleteTicket,createDeleteStorageTransport} from "./shared-delete-worker.mjs";
export {createDeleteStorageTransport};
export function createUploadCleanupStore({supabaseUrl,serviceKey,fetcher=fetch}){
 const u=new URL(supabaseUrl);if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/"||!serviceKey)throw Error("cleanup config");
 async function rpc(name,body){const r=await fetcher(u.origin+"/rest/v1/rpc/"+name,{method:"POST",headers:{authorization:"Bearer "+serviceKey,apikey:serviceKey,"content-type":"application/json"},body:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(10000)});if(!r.ok)throw Error("cleanup receipt");const data=await r.json();if(!data||typeof data!=="object"||Array.isArray(data))throw Error("invalid receipt");return data;}
 return {plan:(owner,batch)=>rpc("ai_shared_upload_cleanup_plan_v2",{p_owner:owner,p_batch:batch}),ack:(owner,batch,path)=>rpc("ai_shared_upload_cleanup_ack_v2",{p_owner:owner,p_batch:batch,p_path:path,p_absent:true}),finalize:(owner,batch)=>rpc("ai_shared_upload_cleanup_finalize_v2",{p_owner:owner,p_batch:batch})};
}
export async function runUploadCleanup({owner,batch,store,storage}){
 const result=await runDeleteTicket({owner,ticket:batch,storage,store:{plan:async(o,b)=>{const r=await store.plan(o,b);return r.state==="cancelling"?{...r,state:"deleting"}:r.state==="cancelled"?{...r,state:"deleted"}:r;},ack:store.ack,finalize:store.finalize}});
 if(result.state==="deleted")return {...result,state:"cancelled"};
 if(result.state==="deleting")return {...result,state:"cancelling"};
 return result;
}
