import test from "node:test";
import assert from "node:assert/strict";
import {planRound,participantMessages} from "../supabase/functions/genapi/multi-plan.mjs";
const ids=["gpt-6-sol","gpt-5-6-sol","gpt-5-6-luna","gpt-5-6-terra","gpt-4-1-mini","deepseek-v4-1-flash","deepseek-v3-2","deepseek-v3","gemini-3-7-flash","gemini-3-8-flash","gemini-2-5-flash-lite","grok-4-7","grok-4-6","grok-4","grok-4-3"];
const env=k=>({GENAPI_MULTI_PILOT_USER_IDS:"owner",GENAPI_TEXT_PILOT_USER_IDS:"owner",GENAPI_TEXT_PILOT_MODELS:ids.join(",")})[k];
const activeIds=ids;
const body={prompt:"Discuss",participants:activeIds.map((modelId,i)=>({modelId,name:modelId,length:"short",privateMemory:"private-"+i}))};
test("all fifteen currently listed models retain order and receive earlier replies only",()=>{
 const plan=planRound(body,env,"owner");
 const replies=[];
 for(let i=0;i<activeIds.length;i++){
  const context=participantMessages(plan,i,replies).map(m=>m.content).join("");
  assert.ok(context.includes("private-"+i+'"'));
  for(let j=0;j<activeIds.length;j++)if(j!==i)assert.ok(!context.includes("private-"+j+'"'));
  for(let j=0;j<i;j++)assert.ok(context.includes("reply-"+j+'"'));
  replies.push({modelId:activeIds[i],text:"reply-"+i});
 }
});
test("rejects unauthorized users, duplicate IDs, and unavailable models",()=>{
 assert.throws(()=>planRound(body,env,"other"),/multi_denied/);
 for(const retired of ["grok-3","gemini-2-5-flash"])assert.throws(()=>planRound({...body,participants:[body.participants[0],{modelId:retired,name:"Retired",length:"short"}]},env,"owner"),/invalid_model/);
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

test("expanded history modes retain recent rounds in order",()=>{
 const previous=Array.from({length:5000},(_,i)=>({text:"history-"+i}));
 for(const [historyMode,count] of [["economy",100],["standard",200],["extended",500]]){
  const plan=planRound({...body,historyMode},env,"owner");
  const messages=participantMessages(plan,0,[],previous);
  const transcript=JSON.parse(messages.slice(2).map(m=>m.content).join(""));
  assert.equal(transcript.previous.length,count);
  assert.equal(transcript.previous[0].text,"history-"+(5000-count));
  assert.equal(transcript.previous.at(-1).text,"history-4999");
 }
 assert.equal(previous.length,5000);
});
test("large old history does not crowd out current replies",()=>{
 const plan=planRound(body,env,"owner");
 const messages=participantMessages(plan,1,[{modelId:ids[0],text:"current-reply"}],Array.from({length:500},()=>({text:"x".repeat(5000)})));
 assert.ok(messages.map(m=>m.content).join("").includes("current-reply"));
 assert.ok(messages.reduce((n,m)=>n+m.content.length,0)<=60000);
});

test("independent mode persists and every one of fifteen receives no same-round answers, sequential default unchanged",()=>{
 const plan=planRound({...body,discussionMode:"independent",sharePreviousRounds:false},env,"owner");assert.equal(plan.discussionMode,"independent");
 const replies=[];
 for(let i=0;i<activeIds.length;i++){
  const messages=participantMessages(plan,i,replies,[{id:"old",text:"old-secret"}],[],true),transcript=JSON.parse(messages.slice(2).map(m=>m.content).join(""));
  assert.deepEqual(transcript.replies,[]);assert.equal(transcript.missingParticipants,undefined);assert.deepEqual(transcript.previous,[]);
  for(let j=0;j<i;j++)assert.ok(!messages.map(m=>m.content).join("").includes("private-answer-"+j));
  replies.push({index:i,modelId:activeIds[i],text:"private-answer-"+i});
 }
 assert.throws(()=>planRound({...body,discussionMode:"unknown"},env,"owner"),/invalid_discussion_mode/);
});
