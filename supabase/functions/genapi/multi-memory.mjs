// Retrieval over already authorized, branch-scoped records. Storage and semantic
// embeddings are separate adapters; this module does not claim semantic search.
const words=s=>new Set(String(s).toLowerCase().match(/[\p{L}\p{N}]{3,}/gu)||[]);
export function selectMemory({chatId,branchId,participantId,query,records,maxChars=12000}){
 if(!chatId||!branchId||!participantId||!Number.isSafeInteger(maxChars)||maxChars<0)throw new Error("invalid_scope");
 const terms=words(query);
 const candidates=records.filter(r=>r.chatId===chatId&&r.branchId===branchId&&(r.visibility==="shared"||r.visibility==="private"&&r.participantId===participantId)&&typeof r.text==="string"&&r.text.trim()&&r.active!==false);
 const ranked=candidates.map(r=>({r,score:[...words(r.text)].filter(w=>terms.has(w)).length+ (r.pinned===true?1000:0)})).filter(x=>x.score>0).sort((a,b)=>b.score-a.score);
 const selected=[],seen=new Set();let used=0;
 for(const {r} of ranked){
  if(seen.has(r.id))continue;
  const item={id:r.id,text:r.text,sourceMessageIds:r.sourceMessageIds??[]};
  const cost=new TextEncoder().encode(JSON.stringify(item)).length+1;
  if(used+cost>maxChars)continue;
  selected.push(item);seen.add(r.id);used+=cost;
 }
 return selected;
}
