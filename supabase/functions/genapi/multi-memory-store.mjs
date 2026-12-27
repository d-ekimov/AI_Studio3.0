// Trusted server client only. Scope must come from an authenticated round.
export function createMemoryStore(client){
 return {async loadAuthorized({userId,chatId,branchId,participantId}){
  if(!userId||!chatId||!branchId||!participantId)throw new Error("invalid_memory_scope");
  const records=[];
  for(const visibility of ["shared","private"]){
   for(let offset=0;;offset+=200){
    let q=client.from("multi_memory_records").select("id,chat_id,branch_id,participant_id,visibility,content,pinned,active,multi_memory_sources(message_id)").eq("user_id",userId).eq("chat_id",chatId).eq("branch_id",branchId).eq("active",true).eq("visibility",visibility);
    if(visibility==="private")q=q.eq("participant_id",participantId);
    const {data,error}=await q.order("id").range(offset,offset+199);
    if(error||!Array.isArray(data))throw new Error("memory_storage_error");
    for(const r of data)records.push({id:r.id,chatId:r.chat_id,branchId:r.branch_id,participantId:r.participant_id,visibility:r.visibility,text:r.content,pinned:r.pinned,active:r.active,sourceMessageIds:(r.multi_memory_sources??[]).map(s=>s.message_id)});
    if(data.length<200)break;
   }
  }
  return records;
 }};
}
