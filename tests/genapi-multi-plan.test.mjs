import test from "node:test";
import assert from "node:assert/strict";
import {planRound,participantMessages} from "../supabase/functions/genapi/multi-plan.mjs";
const ids=["gpt-6-sol","gpt-5-6-sol","gpt-5-6-luna","gpt-5-6-terra","gpt-4-1-mini","deepseek-v4-1-flash","deepseek-v3-2","deepseek-v3","gemini-3-7-flash","gemini-3-8-flash","gemini-2-5-flash","grok-4-7","grok-4-1","grok-4","grok-3"];
const env=k=>({GENAPI_MULTI_PILOT_USER_IDS:"owner",GENAPI_TEXT_PILOT_USER_IDS:"owner",GENAPI_TEXT_PILOT_MODELS:ids.join(",")})[k];
const body={prompt:"Discuss",participants:ids.map((modelId,i)=>({modelId,name:modelId,length:"short",privateMemory:"private-"+i}))};
test("all fifteen models retain order and receive earlier replies only",()=>{
 const plan=planRound(body,env,"owner");
 const replies=[];
 for(let i=0;i<15;i++){
  const context=participantMessages(plan,i,replies).map(m=>m.content).join("");
  assert.ok(context.includes("private-"+i+'"'));
  for(let j=0;j<15;j++)if(j!==i)assert.ok(!context.includes("private-"+j+'"'));
  for(let j=0;j<i;j++)assert.ok(context.includes("reply-"+j+'"'));
  replies.push({modelId:ids[i],text:"reply-"+i});
 }
});
test("rejects unauthorized users, duplicate IDs, and unavailable models",()=>{
 assert.throws(()=>planRound(body,env,"other"),/multi_denied/);
 assert.throws(()=>planRound({...body,participants:[body.participants[0],body.participants[0]]},env,"owner"),/invalid_model/);
 assert.throws(()=>planRound(body,k=>k==="GENAPI_MULTI_PILOT_USER_IDS"?"owner":"", "owner"),/invalid_model/);
});
test("rejects reordered replies and oversized context rather than silently dropping it",()=>{
 const plan=planRound(body,env,"owner");
 assert.throws(()=>participantMessages(plan,1,[{modelId:ids[2],text:"wrong"}]),/invalid_sequence/);
 assert.throws(()=>participantMessages(plan,1,[{modelId:ids[0],text:"x".repeat(61000)}]),/context_limit/);
});
test("previous rounds are excluded when disabled",()=>{
 const plan=planRound({...body,sharePreviousRounds:false},env,"owner");
 assert.ok(!participantMessages(plan,0,[],[{text:"old-secret"}]).some(m=>m.content.includes("old-secret")));
});
