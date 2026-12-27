import {participantMessages} from "./multi-plan.mjs";
// Execute exactly one step. Store must atomically claim a step and persist its
// outcome; a claimed step is never automatically retried after a crash.
export async function advanceRound({store,roundId,userId,reply,authorize}){
 const round=await store.load(roundId,userId);
 if(!round||round.userId!==userId)throw new Error("round_not_found");
 if(round.status!=="ready")return round;
 const index=round.replies.length;
 if(index>=round.plan.participants.length)throw new Error("invalid_round");
 const participant=round.plan.participants[index];
 let messages;
 try{messages=participantMessages(round.plan,index,round.replies,round.previous??[]);}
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
