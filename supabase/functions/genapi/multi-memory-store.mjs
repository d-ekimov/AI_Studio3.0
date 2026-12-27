// Trusted server client only. Scope must come from an authenticated round.
export function createMemoryStore(client){
 return {async loadAuthorized({userId,chatId,branchId,participantId,query}){
  if(!userId||!chatId||!branchId||!participantId||typeof query!=="string")throw new Error("invalid_memory_scope");
  const {data,error}=await client.rpc("multi_search_memory",{p_user:userId,p_chat:chatId,p_branch:branchId,p_participant:participantId,p_query:query.slice(0,12000),p_limit:200});
  if(error||!Array.isArray(data))throw new Error("memory_storage_error");
  const archive=await client.rpc("multi_search_archive",{p_user:userId,p_chat:chatId,p_branch:branchId,p_query:query.slice(0,12000),p_limit:50});
  if(archive.error||!Array.isArray(archive.data))throw new Error("archive_storage_error");
  const recalled=archive.data.filter(r=>typeof r.id==="string"&&typeof r.content==="string").map(r=>({id:"archive:"+r.id,chatId,branchId,visibility:"shared",text:`${r.role==="user"?"User":r.participant_id??"Assistant"}: ${r.content.slice(0,4000)}`,active:true,pinned:false,sourceMessageIds:[r.id]}));
  return data.filter(r=>r.chat_id===chatId&&r.branch_id===branchId&&r.active&&(r.visibility==="shared"||r.visibility==="private"&&r.participant_id===participantId)).map(r=>({id:r.id,chatId:r.chat_id,branchId:r.branch_id,participantId:r.participant_id,visibility:r.visibility,text:r.content,pinned:r.pinned,active:r.active,sourceMessageIds:r.source_ids??[]})).concat(recalled);
 }};
}
