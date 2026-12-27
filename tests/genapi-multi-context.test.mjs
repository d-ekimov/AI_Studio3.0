import test from "node:test";
import assert from "node:assert/strict";
import {selectRecentHistory} from "../supabase/functions/genapi/multi-context.mjs";
const history=Array.from({length:5000},(_,i)=>({role:i%2?"assistant":"user",content:"message-"+i}));
test("history modes retain latest messages without mutating original",()=>{
 for(const [mode,count] of [["economy",100],["standard",200],["extended",500]]){
  const result=selectRecentHistory(history,{mode});
  assert.equal(result.length,count);
  assert.equal(result[0].content,"message-"+(5000-count));
  assert.equal(result.at(-1).content,"message-4999");
 }
 assert.equal(history.length,5000);
});
test("serialized history respects budget and stays chronological",()=>{
 const result=selectRecentHistory(history,{maxChars:200});
 assert.ok(result.length>0);
 assert.ok(JSON.stringify(result).length<=200);
 assert.equal(result.at(-1).content,"message-4999");
});
test("invalid settings rejected",()=>{
 assert.throws(()=>selectRecentHistory(history,{mode:"invalid"}));
 assert.throws(()=>selectRecentHistory(history,{maxChars:-1}));
});
