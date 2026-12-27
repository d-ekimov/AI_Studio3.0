import test from "node:test";
import assert from "node:assert/strict";
import {selectMemory} from "../supabase/functions/genapi/multi-memory.mjs";
const scope={chatId:"chat",branchId:"branch",participantId:"gpt",query:"Агита корабль"};
const record=(id,extra={})=>({id,chatId:"chat",branchId:"branch",visibility:"shared",text:"Агита нашла корабль",sourceMessageIds:["message-1"],...extra});
test("retrieves early relevant memories among 5000 unrelated records",()=>{
 const records=[record("early"),...Array.from({length:5000},(_,i)=>record("later-"+i,{text:"Обычный разговор"}))];
 assert.deepEqual(selectMemory({...scope,records}).map(r=>r.id),["early"]);
});
test("isolates chats, branches and private participant memory",()=>{
 const records=[record("shared"),record("own",{visibility:"private",participantId:"gpt"}),record("peer",{visibility:"private",participantId:"grok"}),record("other",{chatId:"other"}),record("branch",{branchId:"other"}),record("inactive",{active:false})];
 assert.deepEqual(selectMemory({...scope,records}).map(r=>r.id),["shared","own"]);
});
test("preserves provenance and respects character budget",()=>{
 const records=[record("large",{text:"Агита ".repeat(3000)}),record("small",{pinned:true}),record("small")];
 const result=selectMemory({...scope,records,maxChars:200});
 assert.equal(result.length,1);assert.equal(result[0].id,"small");assert.deepEqual(result[0].sourceMessageIds,["message-1"]);
});
