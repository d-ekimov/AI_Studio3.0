import {selectMemory} from "./multi-memory.mjs";
import {participantMessages} from "./multi-plan.mjs";
// Execute exactly one step. Store must atomically claim a step and persist its
// outcome; a claimed step is never automatically retried after a crash.
export async function advanceRound({store,roundId,userId,reply,authorize,memoryStore}){
 const round=await store.load(roundId,userId);
 if(!round||round.userId!==userId)throw new Error("round_not_found");
 if(round.status!=="ready")return round;
 const index=round.replies.length;
 if(index>=round.plan.participants.length)throw new Error("invalid_round");
 const participant=round.plan.participants[index];
 let messages;
 let memories=[];
 if(memoryStore){
  if(!round.chatId||!round.branchId)throw new Error("invalid_memory_scope");
  const scope={userId,chatId:round.chatId,branchId:round.branchId,participantId:participant.modelId};
  const query=[round.plan.prompt,...round.replies.map(r=>r.text)].join("\n");
  const records=await memoryStore.loadAuthorized({...scope,query});
  const visible=round.plan.sharePreviousRounds===false?records.filter(r=>r.visibility==='private'&&r.participantId===participant.modelId):records;
  memories=selectMemory({...scope,query,records:visible,maxChars:12000});
 }
 try{messages=participantMessages(round.plan,index,round.replies,round.previous??[],memories);}
 catch(e){return store.stop(roundId,userId,index,"context_limit");}
 if(!await authorize({round,participant,messages}))return store.stop(roundId,userId,index,"authorization_denied");
 const claim=await store.claim(roundId,userId,index);
 if(!claim)return store.load(roundId,userId);
 let result;
 try{
  result=await reply({modelId:participant.modelId,messages,length:participant.length,attemptId:claim.id});
  if(result?.modelId!==participant.modelId||typeof result.text!=="string"||!result.text.trim()||result.text.length>100000)throw new Error("invalid_reply");
 }catch{
  return store.failClaim(roundId,userId,claim.id,"settlement_unknown");
 }
 // Persistence errors propagate; never resend the upstream request.
 return store.completeClaim(roundId,userId,claim.id,{modelId:participant.modelId,text:result.text,usage:result.usage??null});
}
