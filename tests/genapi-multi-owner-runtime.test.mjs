import test from "node:test";
import assert from "node:assert/strict";
import {createOwnerRuntime} from "../supabase/functions/genapi/multi-owner-runtime.mjs";
test("owner runtime denies other users before storage access",async()=>{
 const client={rpc(){throw new Error("unexpected storage access")}};
 const runtime=createOwnerRuntime(client,k=>({GENAPI_MULTI_OWNER_DIRECT:"true",GENAPI_MULTI_PILOT_USER_IDS:"owner"}[k]));
 assert.equal(await runtime.authorize({round:{userId:"owner"}}),true);
 assert.equal(await runtime.authorize({round:{userId:"other"}}),false);
 await assert.rejects(runtime.listChats("other"),/multi_denied/);
 await assert.rejects(runtime.createRound({userId:"other"}),/multi_denied/);
});
test("archive recall and scoped private records are combined",async()=>{
 const calls=[];
 const client={async rpc(name,args){calls.push([name,args]);return {data:name==="multi_search_archive"?[{id:"old",content:"old event",role:"user"}]:[{id:"own",chat_id:"c",branch_id:"b",active:true,visibility:"private",participant_id:"p",content:"own memory"},{id:"other",chat_id:"c",branch_id:"b",active:true,visibility:"private",participant_id:"q",content:"secret"}]};}};
 const runtime=createOwnerRuntime(client,()=>undefined);
 const rows=await runtime.memoryStore.loadAuthorized({userId:"u",chatId:"c",branchId:"b",participantId:"p",query:"event"});
 assert.deepEqual(rows.map(r=>r.id),["own","archive:old"]);
 assert.equal(calls[1][1].p_user,"u");
 assert.equal(calls[1][1].p_branch,"b");
});
