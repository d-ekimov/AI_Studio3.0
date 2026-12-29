// Strict candidate scoped context for a current authenticated native attempt.
// New managed records are inactive in the legacy table; no fallback if scoped mode fails.
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const exact=(x,k)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===k.length&&k.every(a=>Object.hasOwn(x,a));
export function verifiedMultiMemorySession(authorization,owner){
 if(typeof authorization!=="string"||!authorization.startsWith("Bearer ")||!uuid.test(owner))throw Error("memory_auth");
 try{const b=authorization.slice(7).split(".");if(b.length!==3)throw Error();const raw=b[1].replace(/-/g,"+").replace(/_/g,"/");const p=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(raw),c=>c.charCodeAt(0))));if(p.sub!==owner||!uuid.test(p.session_id)||p.role!=="authenticated"||p.client_id!=null||!["aal1","aal2"].includes(p.aal))throw Error();return {session:p.session_id,aal:p.aal};}catch{throw Error("memory_auth");}
}
function validScopedResult(x,s){
 if(!exact(x,["state","ownerId","chatId","branchId","roundId","attemptId","participantId","revision","records"])||x.state!=="ok"||x.ownerId!==s.userId||x.chatId!==s.chatId||x.branchId!==s.branchId||x.roundId!==s.roundId||x.attemptId!==s.attemptId||x.participantId!==s.participantId||!Number.isSafeInteger(x.revision)||x.revision<0||!Array.isArray(x.records)||x.records.length>250)throw Error("memory_context_unverified");
 const seen=new Set();for(const r of x.records){if(!exact(r,["id","chatId","branchId","participantId","visibility","text","pinned","active","sourceMessageIds"])||!(uuid.test(r.id)||typeof r.id==="string"&&r.id.startsWith("archive:")&&uuid.test(r.id.slice(8)))||seen.has(r.id)||r.chatId!==s.chatId||r.branchId!==s.branchId||!(r.visibility==="private"&&r.participantId===s.participantId||r.visibility==="shared"&&(r.participantId===null||typeof r.participantId==="string"&&r.participantId.length<=120))||typeof r.text!=="string"||!r.text.trim()||new TextEncoder().encode(r.text).length>48000||typeof r.pinned!=="boolean"||r.active!==true||!Array.isArray(r.sourceMessageIds)||r.sourceMessageIds.length>10000||!r.sourceMessageIds.every(v=>uuid.test(v))||new Set(r.sourceMessageIds).size!==r.sourceMessageIds.length)throw Error("memory_context_unverified");seen.add(r.id);}
 return x.records.map(r=>Object.freeze({...r,sourceMessageIds:Object.freeze([...r.sourceMessageIds])}));
}
// Trusted server client only. Scope must come from an authenticated round.
export function createMemoryStore(client,{scopedEnabled=false}={}){
 return {async loadAuthorized(scope){
  const {userId,chatId,branchId,participantId,query,roundId,attemptId,session,aal}=scope;
  if(scopedEnabled===true){if(![userId,chatId,branchId,roundId,attemptId,session].every(v=>uuid.test(v))||typeof participantId!=="string"||!participantId.trim()||participantId.length>120||!["aal1","aal2"].includes(aal))throw Error("memory_context_unverified");const {data,error}=await client.rpc("multi_041_memory_context_v3",{p_owner:userId,p_session:session,p_aal:aal,p_chat:chatId,p_branch:branchId,p_round:roundId,p_attempt:attemptId,p_participant:participantId});if(error)throw Error("memory_context_unverified");return validScopedResult(data,scope);}
  if(!userId||!chatId||!branchId||!participantId||typeof query!=="string")throw new Error("invalid_memory_scope");
  const {data,error}=await client.rpc("multi_search_memory",{p_user:userId,p_chat:chatId,p_branch:branchId,p_participant:participantId,p_query:query.slice(0,12000),p_limit:200});
  if(error||!Array.isArray(data))throw new Error("memory_storage_error");
  const archive=await client.rpc("multi_search_archive",{p_user:userId,p_chat:chatId,p_branch:branchId,p_query:query.slice(0,12000),p_limit:50});
  if(archive.error||!Array.isArray(archive.data))throw new Error("archive_storage_error");
  const recalled=archive.data.filter(r=>typeof r.id==="string"&&typeof r.content==="string").map(r=>({id:"archive:"+r.id,chatId,branchId,visibility:"shared",text:`${r.role==="user"?"User":r.participant_id??"Assistant"}: ${r.content.slice(0,4000)}`,active:true,pinned:false,sourceMessageIds:[r.id]}));
  return data.filter(r=>r.chat_id===chatId&&r.branch_id===branchId&&r.active&&(r.visibility==="shared"||r.visibility==="private"&&r.participant_id===participantId)).map(r=>({id:r.id,chatId:r.chat_id,branchId:r.branch_id,participantId:r.participant_id,visibility:r.visibility,text:r.content,pinned:r.pinned,active:r.active,sourceMessageIds:r.source_ids??[]})).concat(recalled);
 }};
}
