import test from "node:test";
import assert from "node:assert/strict";
import {validateMemoryProposals as validate} from "../supabase/functions/genapi/multi-memory-extract.mjs";
const messages=[{id:"a",visibility:"shared"},{id:"b",visibility:"private",participantId:"one"},{id:"c",visibility:"private",participantId:"two"}];
const run=(ids,visibility)=>validate({messages,participantId:"one",proposals:[{text:"event",visibility,sourceMessageIds:ids}]});
test("shared and own private sources retain provenance",()=>{
 assert.deepEqual(run(["a","a"],"shared")[0].sourceMessageIds,["a"]);
 assert.equal(run(["b"],"private")[0].participantId,"one");
});
test("reject invented sources and private leaks",()=>{
 assert.throws(()=>run(["missing"],"shared"));
 assert.throws(()=>run(["b"],"shared"));
 assert.throws(()=>run(["c"],"private"));
});
