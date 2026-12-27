// Pure validation of proposed memories. No provider calls or database writes.
export function validateMemoryProposals({messages,proposals,participantId}){
 if(!Array.isArray(messages)||!Array.isArray(proposals)||proposals.length>20||!participantId)throw new Error("invalid_extraction");
 const sources=new Map(messages.map(m=>[m.id,m]));
 const result=[];
 for(const p of proposals){
  if(!p||typeof p.text!=="string"||!p.text.trim()||p.text.length>2000||!["shared","private"].includes(p.visibility)||!Array.isArray(p.sourceMessageIds)||!p.sourceMessageIds.length||p.sourceMessageIds.length>20)throw new Error("invalid_proposal");
  const ids=[...new Set(p.sourceMessageIds)];
  for(const id of ids){
   const m=sources.get(id);
   if(!m||!["shared","private"].includes(m.visibility)||m.visibility==="private"&&(m.participantId!==participantId||p.visibility==="shared"))throw new Error("invalid_memory_source");
  }
  result.push({text:p.text.trim(),visibility:p.visibility,participantId:p.visibility==="private"?participantId:null,sourceMessageIds:ids,pinned:false});
 }
 return result;
}
