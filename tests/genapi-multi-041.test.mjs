import test from "node:test";
import assert from "node:assert/strict";
import {advanceRound041,classifyReply,callMultiProvider,createOwnerRuntime041} from "../supabase/functions/genapi/multi-041.mjs";
import {participantMessages} from "../supabase/functions/genapi/multi-plan.mjs";
const scopes={modelId:"gpt-5-6-terra",slug:"gpt-5.6-terra",family:"openai"};
test("Terra accepts exact id or exact OpenAI prefix, rejects other variants",()=>{
 const response=new Response("{}",{status:200});
 const body=model=>({model,choices:[{message:{content:"answer"}}],usage:{total_tokens:12,secret:"not retained"}});
 assert.equal(classifyReply(response,body(scopes.slug),scopes).ok,true);
 const ok=classifyReply(response,body("openai/"+scopes.slug),scopes);
 assert.equal(ok.ok,true);assert.deepEqual(ok.usage,{total_tokens:12});
 const wrong=classifyReply(response,body("gpt-5.6-terra-pro"),scopes);
 assert.equal(wrong.unknown,true);assert.equal(wrong.reason,"model_mismatch");
 assert.equal(classifyReply(response,body("other/"+scopes.slug),scopes).ok,false);
 assert.equal(classifyReply(response,{model:scopes.slug,choices:[{message:{content:null,refusal:"Нет."}}]},scopes).text,"Нет.");
});
test("Known HTTP rejection differs from accepted/timeout and never assumes cost",async()=>{
 assert.equal(classifyReply(new Response("{}",{status:422}),{},scopes).unknown,false);
 assert.equal(classifyReply(new Response("{}",{status:422}),{request_id:123},scopes).unknown,true);
 assert.equal(classifyReply(new Response("{}",{status:500}),{},scopes).unknown,true);
 const timed=await callMultiProvider({...scopes,transport:async()=>{throw new DOMException("timeout","TimeoutError");}});
 assert.equal(timed.reason,"provider_timeout_unknown");assert.equal(timed.unknown,true);
});
const participants=Array.from({length:15},(_,i)=>({modelId:"m"+i,name:"Model "+i,role:"",tone:"",instructions:"",privateMemory:"private-"+i,length:"long"}));
const plan={participants,prompt:"Synthetic conversation",historyMode:"extended",sharePreviousRounds:true};
test("15 long replies retain each speaker under context cap; full inputs unchanged",()=>{
 const replies=participants.slice(0,14).map((p,i)=>({index:i,modelId:p.modelId,text:"A"+i+"-"+"Я".repeat(9000)}));
 const messages=participantMessages(plan,14,replies,[],[],true);
 assert.ok(messages.reduce((n,m)=>n+m.content.length,0)<=60000);
 const transcript=JSON.parse(messages.slice(2).map(m=>m.content).join(""));
 assert.deepEqual(transcript.replies.map(r=>r.modelId),participants.slice(0,14).map(p=>p.modelId));
 assert.ok(transcript.replies.every((r,i)=>r.text.startsWith("A"+i+"-")&&r.truncated));
 assert.equal(replies[0].text.length,9003);
});
test("skip does not invent a missing reply, later models see only genuine indexed replies",()=>{
 const replies=[{index:0,modelId:"m0",text:"answer 0"},{index:2,modelId:"m2",text:"answer 2"}];
 const messages=participantMessages(plan,3,replies,[],[],true);
 const transcript=JSON.parse(messages.slice(2).map(m=>m.content).join(""));
 assert.deepEqual(transcript.replies.map(r=>r.modelId),["m0","m2"]);
 assert.deepEqual(transcript.missingParticipants,["m1"]);
 assert.ok(!messages.map(m=>m.content).join("").includes("private-0"));
});
const fixture=(count=15)=>{let calls=0;const state={id:"r",userId:"u",chatId:"c",branchId:"b",status:"ready",currentIndex:0,replies:[],plan:{...plan,participants:participants.slice(0,count)}};
 const store={load:async()=>state,
 claim:async(_id,_user,index)=>{if(state.status!=="ready"||state.currentIndex!==index)return null;state.status="claimed";state.attemptId="a"+index;return {...state};},
 sent:async()=>state.status==="claimed"?{...state}:null,
 receive:async(_r,_u,_a,result)=>{state.receipt=result;return state;},
 finish:async(_r,_u,_a)=>{state.replies.push({...state.receipt,index:state.currentIndex});state.receipt=null;state.currentIndex++;state.status=state.currentIndex===state.plan.participants.length?"completed":"ready";return state;},
 fail:async(_r,_u,_a,ambiguous,details)=>{state.status=ambiguous?"settlement_unknown":"stopped";state.reason=details.reason;return state;}
 };
 return {state,store,getCalls:()=>calls,reply:async({modelId})=>{calls++;return {ok:true,modelId,text:"synthetic "+modelId};}};
};
test("repeated/stale advance and concurrent dispatch do not repeat or start the next model",async()=>{
 const x=fixture();const input={...x,roundId:"r",userId:"u",authorize:async()=>true,expectedIndex:0};
 await Promise.all([advanceRound041(input),advanceRound041(input)]);assert.equal(x.getCalls(),1);
 await advanceRound041(input);assert.equal(x.getCalls(),1);
 await advanceRound041({...input,expectedIndex:1});assert.equal(x.getCalls(),2);
});
test("ambiguous response keeps previous reply, no implicit retry; stop before sent never calls provider",async()=>{
 const x=fixture();const input={...x,roundId:"r",userId:"u",authorize:async()=>true,expectedIndex:0};
 await advanceRound041(input);
 let attempted=0;const unknownReply=async()=>{attempted++;return {ok:false,unknown:true,reason:"model_mismatch"};};
 await advanceRound041({...input,expectedIndex:1,reply:unknownReply});assert.equal(x.state.status,"settlement_unknown");
 await advanceRound041({...input,expectedIndex:1,reply:unknownReply});assert.equal(attempted,1);assert.equal(x.state.replies.length,1);
 const y=fixture();y.store.sent=async()=>{y.state.status="stopped";return null;};
 await advanceRound041({...y,roundId:"r",userId:"u",expectedIndex:0,authorize:async()=>true});assert.equal(y.getCalls(),0);
});
test("authorization and context preparation failures are pre-dispatch and scoped",async()=>{
 const x=fixture();
 await advanceRound041({...x,roundId:"r",userId:"u",expectedIndex:0,authorize:async()=>false});
 assert.equal(x.getCalls(),0);assert.equal(x.state.reason,"authorization_denied");
 const runtime=createOwnerRuntime041({rpc(){throw new Error("unexpected access");}},()=>undefined);
 await assert.rejects(runtime.listChats("unapproved"),/multi_denied/);
});
for(const count of [2,5,15]) test("owner runner advances exactly "+count+" models in order",async()=>{
 const x=fixture(count);for(let i=0;i<count;i++)await advanceRound041({...x,roundId:"r",userId:"u",expectedIndex:i,authorize:async()=>true});
 assert.equal(x.getCalls(),count);assert.equal(x.state.status,"completed");assert.deepEqual(x.state.replies.map(r=>r.modelId),participants.slice(0,count).map(p=>p.modelId));
});
test("first model technical rejection does not fabricate a reply",async()=>{
 const x=fixture();let calls=0;const run={...x,roundId:"r",userId:"u",expectedIndex:0,authorize:async()=>true,reply:async()=>{calls++;return {ok:false,unknown:false,reason:"provider_rejected",httpStatus:422};}};
 await advanceRound041(run);await advanceRound041(run);assert.equal(calls,1);assert.equal(x.state.replies.length,0);assert.equal(x.state.status,"stopped");
});
