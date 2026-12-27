import {createRoundStore} from "./multi-round-store.mjs";
import {createMemoryStore} from "./multi-memory-store.mjs";
export function createOwnerRuntime(client,env){
 const store=createRoundStore(client);
 const allowed=userId=>env("GENAPI_MULTI_OWNER_DIRECT")==="true"&&(env("GENAPI_MULTI_PILOT_USER_IDS")||"").split(",").map(x=>x.trim()).includes(userId);
 return {
  store,memoryStore:createMemoryStore(client),
  authorize:async({round})=>allowed(round.userId),
  async listChats(userId){
   if(!allowed(userId))throw new Error("multi_denied");
   const {data,error}=await client.rpc("multi_list_chats",{p_user:userId});
   if(error||!Array.isArray(data))throw new Error("chat_list_failed");
   return data;
  },
  async restoreMessages({userId,chatId,branchId,before=null}){
   if(!allowed(userId))throw new Error("multi_denied");
   const {data,error}=await client.rpc("multi_restore_messages",{p_user:userId,p_chat:chatId,p_branch:branchId,p_before:before,p_limit:20});
   if(error||!Array.isArray(data))throw new Error("restore_failed");
   return data;
  },
  async createRound({userId,chatId,branchId,roundId,plan}){
   if(!allowed(userId))throw new Error("multi_denied");
   const {error}=await client.rpc("multi_create_owner_round",{p_user:userId,p_chat:chatId,p_branch:branchId,p_round:roundId,p_plan:plan});
   if(error)throw new Error("round_creation_failed");
   const round=await store.load(roundId,userId);
   if(!round||round.chatId!==chatId||round.branchId!==branchId)throw new Error("round_scope_mismatch");
   return round;
  }
 };
}
