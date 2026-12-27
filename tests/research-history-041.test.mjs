import test from "node:test";
import assert from "node:assert/strict";
import {researchHistoryAction} from "../supabase/functions/research/history.mjs";
const owner="11111111-1111-4111-8111-111111111111",other="22222222-2222-4222-8222-222222222222",id="33333333-3333-4333-8333-333333333333",chatId="44444444-4444-4444-8444-444444444444",requestId="55555555-5555-4555-8555-555555555555",answerRequestId="66666666-6666-4666-8666-666666666666";
const job={id,chat_id:chatId,user_id:owner,request_id:requestId,query:"synthetic question",status:"ready",mode:"web",updated_at:"2026-01-01"};
const step_key="answer:deepseek:"+answerRequestId;
const report={content:"Synthetic report [S1]",model:"deepseek",research_job_id:id,citations:[{source_id:id,label:"S1",url:"https://example.org",title:"Example",quote:"synthetic"}],extra_internal:"must not expose"};
function fixture({foreign=false,status="succeeded",files=[]}={}){
 const calls=[];
 return {calls,store:{
  job:async(jobId,userId)=>{calls.push(["job",jobId,userId]);return {...job,user_id:foreign?other:owner};},
  rest:async(path,method="GET")=>{
   assert.equal(method,"GET");calls.push(["read",path]);
   if(path.startsWith("research_jobs?")){assert.match(path,new RegExp("user_id=eq."+owner));return [job];}
   if(path.startsWith("ai_chats?")){assert.ok(path.includes("user_id=eq."+owner));return [{id:chatId,user_id:owner,model:"deepseek",title:"Исследование AI Studio"}];}
   if(path.startsWith("ai_messages?")){assert.ok(path.includes("chat_id=eq."+chatId));return [{attachments:files}];}
   if(path.startsWith("research_calls?")){assert.ok(path.includes("job_id=eq."+id));assert.ok(path.includes("user_id=eq."+owner));return [{step_key,status,result:report}];}
   throw Error("unexpected");
  }
 }};
}
test("history pagination and owner filter only read bounded metadata",async()=>{
 const f=fixture();assert.deepEqual(await researchHistoryAction(f.store,owner,{action:"history-list",offset:20}),{items:[{jobId:id,query:job.query,status:"ready",mode:"web",updatedAt:job.updated_at}],nextOffset:null});
 assert.ok(f.calls[0][1].includes("limit=21&offset=20"));
 await assert.rejects(researchHistoryAction(f.store,owner,{action:"history-list",offset:-1}));
});
test("read-only restoration respects owner, exact answer ID and owned file",async()=>{
 const files=[{name:"note.txt",path:owner+"/chat/"+chatId+"/"+answerRequestId+".txt",mime:"text/plain",size:5}];
 const f=fixture({files});const restored=await researchHistoryAction(f.store,owner,{action:"history-restore",id});
 assert.deepEqual(restored,{jobId:id,chatId,requestId,query:job.query,mode:"web",model:"deepseek-v4-1-flash",answerRequestId,answerStatus:"succeeded",attachments:files});
 const g=fixture({foreign:true});
 await assert.rejects(researchHistoryAction(g.store,owner,{action:"history-restore",id}));assert.equal(g.calls.length,1);
 const h=fixture({files:[{...files[0],path:files[0].path.replace(owner,other)}]});
 await assert.rejects(researchHistoryAction(h.store,owner,{action:"history-restore",id}));
});
test("answer status returns verified saved report, uncertain state stays unknown, no provider call",async()=>{
 const body={action:"answer-status",id,answerRequestId,model:"deepseek-v4-1-flash"};
 const f=fixture();const actual=await researchHistoryAction(f.store,owner,body);
 assert.equal(actual.status,"succeeded");assert.equal(actual.report.content,report.content);assert.equal(actual.report.extra_internal,undefined);
 const uncertain=fixture({status:"unknown"});assert.deepEqual(await researchHistoryAction(uncertain.store,owner,body),{status:"unknown"});
 const wrong=fixture();await assert.rejects(researchHistoryAction(wrong.store,owner,{...body,answerRequestId:other})); // fixture does not match that receipt
});
