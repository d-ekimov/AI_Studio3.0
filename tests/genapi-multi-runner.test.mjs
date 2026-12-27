import test from "node:test";
import assert from "node:assert/strict";
import {advanceRound} from "../supabase/functions/genapi/multi-runner.mjs";
test("runner retrieves only scoped participant memories before sending",async()=>{
 const round={userId:"u",chatId:"c",branchId:"b",status:"ready",replies:[],plan:{prompt:"корабль",participants:[{modelId:"gpt",length:"short"}]}};
 const record=(id,extra={})=>({id,chatId:"c",branchId:"b",visibility:"shared",text:"корабль "+id,...extra});
 const store={load:async()=>round,claim:async()=>({id:"a"}),completeClaim:async(...args)=>args.at(-1)};
 const memoryStore={loadAuthorized:async scope=>{
  assert.equal(scope.userId,"u");assert.equal(scope.participantId,"gpt");
  return [record("early"),record("own",{visibility:"private",participantId:"gpt"}),record("peer",{visibility:"private",participantId:"other"}),record("foreign",{chatId:"other"})];
 }};
 const result=await advanceRound({store,memoryStore,roundId:"r",userId:"u",authorize:async()=>true,reply:async({messages})=>{
  const text=messages.map(m=>m.content).join("");
  assert.ok(text.includes("корабль early"));assert.ok(text.includes("корабль own"));
  assert.ok(!text.includes("корабль peer"));assert.ok(!text.includes("корабль foreign"));
  return {modelId:"gpt",text:"ok"};
 }});
 assert.equal(result.text,"ok");
});
