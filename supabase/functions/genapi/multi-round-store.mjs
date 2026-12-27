// Server-only adapter. Supply a trusted service client and authenticated user ID.
const unpack=({data,error})=>{if(error)throw new Error("round_storage_error");return data;};
const map=r=>r?{id:r.id,userId:r.user_id,chatId:r.chat_id,branchId:r.branch_id,plan:r.plan,previous:r.previous,replies:r.replies,status:r.status,attemptId:r.attempt_id,reason:r.reason}:null;
export function createRoundStore(client){
 const load=async(id,user)=>map(unpack(await client.from("multi_rounds").select("*").eq("id",id).eq("user_id",user).maybeSingle()));
 const transition=async(name,id,user,extra)=>{
  const rows=unpack(await client.rpc(name,{p_round:id,p_user:user,...extra}));
  if(rows?.length===1)return map(rows[0]);
  throw new Error("round_transition_conflict");
 };
 return {
  load,
  async claim(id,user,index){
   const attempt=unpack(await client.rpc("multi_claim",{p_round:id,p_user:user,p_index:index}));
   return attempt?{id:attempt}:null;
  },
  completeClaim:(id,user,attempt,reply)=>transition("multi_finish",id,user,{p_attempt:attempt,p_reply:reply}),
  failClaim:(id,user,attempt)=>transition("multi_fail",id,user,{p_attempt:attempt}),
  stop:(id,user,index,reason)=>transition("multi_stop",id,user,{p_index:index,p_reason:reason})
 };
}
