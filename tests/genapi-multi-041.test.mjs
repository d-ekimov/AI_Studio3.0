import test from "node:test";
import assert from "node:assert/strict";
import {advanceRound041,classifyReply,callMultiProvider,chatCompletionLimit,createOwnerRuntime041,publicRoundForClient} from "../supabase/functions/genapi/multi-041.mjs";
import {participantMessages} from "../supabase/functions/genapi/multi-plan.mjs";
const scopes={modelId:"gpt-5-6-terra",slug:"gpt-5-6-terra",family:"openai"};
test("Terra accepts exact id or exact OpenAI prefix, rejects other variants",()=>{
 const response=new Response("{}",{status:200});
 const body=model=>({model,choices:[{message:{content:"answer"}}],usage:{total_tokens:12,secret:"not retained"}});
 assert.equal(classifyReply(response,body(scopes.slug),scopes).ok,true);
 const ok=classifyReply(response,body("openai/"+scopes.slug),scopes);
 assert.equal(ok.ok,true);assert.deepEqual(ok.usage,{total_tokens:12});
 assert.equal(classifyReply(response,body("gpt-5.6-terra"),scopes).ok,true);
 assert.equal(classifyReply(response,body("openai/gpt-5.6-terra"),scopes).ok,true);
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

test("real gateway action contract: owner gate, Terra sequence, stale advance, capability and controls",async()=>{
 const {createHandler}=await import("../supabase/functions/genapi/index.ts");
 const ids=["gpt-4-1-mini","gpt-5-6-terra"],r="00000000-0000-0000-0000-000000000001",c="00000000-0000-0000-0000-000000000002",b="00000000-0000-0000-0000-000000000003";
 const values={GENAPI_API_KEY:"fake-key",GENAPI_ALLOWED_USER_IDS:"owner,guest",GENAPI_ALLOWED_ORIGINS:"https://studio.example",SUPABASE_URL:"https://project.supabase.co",SUPABASE_ANON_KEY:"test-pub",GENAPI_MULTI_OWNER_DIRECT:"true",GENAPI_MULTI_PILOT_USER_IDS:"owner",GENAPI_TEXT_PILOT_USER_IDS:"owner",GENAPI_TEXT_PILOT_MODELS:ids.join(",")};
 let state,receipt,user="owner",calls=[],schemaReady=true;
 const store={load:async()=>state,claim:async(_id,u,index)=>{
   assert.equal(u,"owner");if(state.status!=="ready"||state.currentIndex!==index)return null;state.status="claimed";state.attemptId="a-"+index;return {...state};
 },sent:async()=>state,receive:async(_r,_u,_a,result)=>{receipt=result;return state;},finish:async()=>{
   state.replies.push({...receipt,index:state.currentIndex});state.currentIndex++;state.status=state.currentIndex===ids.length?"completed":"ready";return state;
 },fail:async()=>{throw new Error("unexpected failure");}};
 const runtime={controlsVersion:1,version:async()=>schemaReady,store,authorize:async()=>true,
 createRound:async({userId,chatId,branchId,roundId,plan})=>state={id:roundId,userId,chatId,branchId,plan,previous:[],status:"ready",currentIndex:0,replies:[]},
 listChats:async(u)=>{assert.equal(u,"owner");return {chats:[],nextCursor:null};},
 restoreMessages:async()=>({messages:[],nextBefore:null}),
 metadata:async()=>({ok:true}),
 deleteChats:async(_u,chatIds)=>{assert.equal(chatIds,null);return {ok:true,deleted:0};},
 control:async()=>state
 };
 const handler=createHandler({env:k=>values[k],multiRuntime:runtime,now:()=>1000,fetcher:async(url,init)=>{
   if(url.endsWith("/auth/v1/user"))return Response.json({id:user,factors:[]});
   assert.equal(url,"https://proxy.gen-api.ru/v1/chat/completions");const input=JSON.parse(init.body);calls.push(input);
   return Response.json({model:input.model==="gpt-5-6-terra"?"openai/gpt-5.6-terra":input.model,choices:[{message:{content:input.model==="gpt-4.1-mini"?"first genuine answer":"terra genuine answer"}}],usage:{total_tokens:5}});
 }});
 const request=async(body)=>{const res=await handler(new Request("https://project.supabase.co/functions/v1/genapi",{method:"POST",headers:{authorization:"Bearer a.b.c","content-type":"application/json"},body:JSON.stringify(body)}));return {status:res.status,data:await res.json()};};
 assert.equal((await request({action:"multi-capabilities"})).data.controlsVersion,1);
 schemaReady=false;assert.equal((await request({action:"multi-capabilities"})).data.enabled,false);schemaReady=true;
 user="guest";assert.equal((await request({action:"multi-list"})).status,403);user="owner";
 let created=await request({action:"multi-create",chatId:c,branchId:b,roundId:r,prompt:"synthetic",participants:ids.map(modelId=>({modelId,name:modelId,length:"short"}))});
 assert.equal(created.status,200);assert.equal(calls.length,0);
 let first=await request({action:"multi-advance",roundId:r,expectedIndex:0});assert.equal(first.status,200);assert.equal(first.data.currentIndex,1);assert.equal(calls.length,1);
 await request({action:"multi-advance",roundId:r,expectedIndex:0});assert.equal(calls.length,1);
 let last=await request({action:"multi-advance",roundId:r,expectedIndex:1});assert.equal(last.status,200);assert.equal(last.data.status,"completed");assert.deepEqual(last.data.replies.map(r=>r.modelId),ids);assert.equal(calls.length,2);
 assert.equal(calls[0].max_tokens,512);assert.equal(calls[0].max_completion_tokens,undefined);
 assert.equal(calls[1].model,"gpt-5-6-terra");assert.equal(calls[1].max_tokens,512);assert.equal(calls[1].max_completion_tokens,undefined);
 assert.ok(calls[1].messages.map(m=>m.content).join("").includes("first genuine answer"));
 assert.equal((await request({action:"multi-status",roundId:r})).data.status,"completed");assert.equal(calls.length,2);
 assert.equal((await request({action:"multi-reconcile",roundId:r,decision:"skip_unknown"})).status,400);
 assert.equal((await request({action:"multi-delete",all:true})).status,400);
 assert.deepEqual((await request({action:"multi-delete",allHistory:true,confirmed:true})).data,{ok:true,deleted:0});
 assert.equal(calls.length,2);
});

 test("Terra uses the listed proxy ID and a bounded token limit without fallback",async()=>{
 const messages=[{role:"user",content:"synthetic"}];let calls=[];
 const reply=await callMultiProvider({...scopes,messages,length:"short",transport:async(_key,payload)=>{calls.push(payload);return new Response(JSON.stringify({error:{code:"unsupported_parameter",param:"max_completion_tokens",message:"private sentinel"}}),{status:400});}});
 assert.equal(calls.length,1);assert.deepEqual(calls[0],{model:scopes.slug,messages,max_tokens:512,stream:false});
 assert.equal(reply.reason,"provider_completion_limit_rejected");assert.equal(reply.unknown,false);assert.ok(!JSON.stringify(reply).includes("private sentinel"));
 assert.deepEqual(chatCompletionLimit("gpt-4-1-mini",512),{max_tokens:512});
 assert.throws(()=>chatCompletionLimit(scopes.modelId,0),/invalid_completion_limit/);
 assert.equal(classifyReply(new Response("{}",{status:400}),{error:{param:"max_tokens",message:"private text"}},scopes).reason,"provider_unsupported_max_tokens");
 assert.equal(classifyReply(new Response("{}",{status:400}),{error:{param:"model"},request_id:77},scopes).unknown,true);
 const nested=classifyReply(new Response("{}",{status:422}),{errors_validation:{model:["private request detail"]}},scopes);
 assert.equal(nested.reason,"provider_model_rejected");assert.ok(!JSON.stringify(nested).includes("private request detail"));
 assert.equal(classifyReply(new Response("{}",{status:400}),{error:{code:"arbitrary_private_value"}},scopes).reason,"provider_rejected");
 });

test("signed 0.4.0 status and advance cannot misread or dispatch a round with skipped participant",async()=>{
 const {createHandler}=await import("../supabase/functions/genapi/index.ts");
 const ids=["gpt-4-1-mini","gpt-5-6-terra","deepseek-v3","grok-4"],roundId="00000000-0000-0000-0000-000000000033",chatId="00000000-0000-0000-0000-000000000034",branchId="00000000-0000-0000-0000-000000000035";
 const replies=[{index:0,modelId:ids[0],text:"A genuine"},{index:2,modelId:ids[2],text:"C genuine"}];
 const state={id:roundId,userId:"owner",chatId,branchId,status:"ready",currentIndex:3,plan:{participants:ids.map(modelId=>({modelId})),prompt:"Synthetic"},replies,steps:[{status:"completed"},{status:"skipped"},{status:"completed"},{status:"waiting"}]};
 const history=[{role:"assistant",participant_id:ids[2],content:"C genuine",sequence_no:3},{role:"assistant",participant_id:ids[0],content:"A genuine",sequence_no:2},{role:"user",content:"Synthetic",sequence_no:1}];
 let claims=0,calls=0;
 const runtime={controlsVersion:1,version:async()=>true,store:{load:async()=>state,claim:async()=>{claims++;throw Error("legacy claim attempted");}},authorize:async()=>true,
 listChats:async()=>({chats:[{chat_id:chatId,branch_id:branchId},{chat_id:"unrelated"}],nextCursor:null}),
 restoreMessages:async()=>({messages:history,nextBefore:null})};
 const values={GENAPI_API_KEY:"fake-key",GENAPI_ALLOWED_USER_IDS:"owner",GENAPI_ALLOWED_ORIGINS:"https://studio.example",SUPABASE_URL:"https://project.supabase.co",SUPABASE_ANON_KEY:"test-pub",GENAPI_MULTI_OWNER_DIRECT:"true",GENAPI_MULTI_PILOT_USER_IDS:"owner",GENAPI_TEXT_PILOT_USER_IDS:"owner",GENAPI_TEXT_PILOT_MODELS:ids.join(",")};
 const handler=createHandler({env:k=>values[k],multiRuntime:runtime,fetcher:async(url)=>{if(url.endsWith("/auth/v1/user"))return Response.json({id:"owner",factors:[]});calls++;throw Error("provider called");}});
 const request=async(body)=>{const res=await handler(new Request("https://project.supabase.co/functions/v1/genapi",{method:"POST",headers:{authorization:"Bearer a.b.c","content-type":"application/json"},body:JSON.stringify(body)}));return {status:res.status,data:await res.json()};};
 for(const action of ["multi-status","multi-advance"]){
  const legacy=await request({action,roundId});
  assert.equal(legacy.status,409);assert.equal(legacy.data.code,"client_upgrade_required");
  assert.match(legacy.data.error,/0\.4\.1/);
 }
 const modern=await request({action:"multi-status",roundId,clientControlsVersion:1});assert.equal(modern.status,200);assert.deepEqual(modern.data.replies,replies);
 assert.equal((await request({action:"multi-list"})).data.chats.length,2);
 assert.deepEqual((await request({action:"multi-restore",chatId,branchId,before:null})).data.messages,history);
 assert.equal(claims,0);assert.equal(calls,0);assert.deepEqual(state.replies,replies);
 const compatible={...state,currentIndex:1,replies:[replies[0]],steps:[{status:"completed"},{status:"waiting"}]};
 assert.deepEqual(publicRoundForClient(compatible,true).replies,[replies[0]]);
});

test("Grok 4.3 Multi-ИИ uses exact proxy model and cap, rejects other Grok versions",async()=>{
 const messages=[{role:"user",content:"synthetic"}],calls=[];
 const scope={modelId:"grok-4-3",slug:"grok-4-3",family:"grok",messages,length:"short"};
 const reply=await callMultiProvider({...scope,transport:async(_key,payload)=>{calls.push(payload);return new Response(JSON.stringify({model:"grok/grok-4.3",choices:[{message:{content:"synthetic reply"}}]}),{status:200});}});
 assert.equal(reply.ok,true);assert.equal(reply.modelId,scope.modelId);assert.deepEqual(calls,[{model:scope.slug,messages,max_tokens:512,stream:false}]);
 for(const model of ["grok-4.1-fast-reasoning","grok-3-beta"])assert.equal(classifyReply(new Response("{}",{status:200}),{model,choices:[{message:{content:"wrong"}}]},scope).reason,"model_mismatch");
});

test("Gemini 2.5 Flash-Lite Multi-ИИ uses exact listed slug and cap, accepts documented native alias only",async()=>{
 const messages=[{role:"user",content:"synthetic"}],calls=[];
 const scope={modelId:"gemini-2-5-flash-lite",slug:"gemini-2-5-flash-lite",family:"gemini",messages,length:"short"};
 const reply=await callMultiProvider({...scope,transport:async(_key,payload)=>{calls.push(payload);return new Response(JSON.stringify({model:"gemini-2.5-flash-lite",choices:[{message:{content:"synthetic reply"}}]}),{status:200});}});
 assert.equal(reply.ok,true);assert.equal(reply.modelId,scope.modelId);assert.deepEqual(calls,[{model:scope.slug,messages,max_tokens:512,stream:false}]);
 for(const model of ["gemini-2.5-flash-preview-04-17","gemini-2.5-flash-lite:thinking","gemini-3-8-flash"])assert.equal(classifyReply(new Response("{}",{status:200}),{model,choices:[{message:{content:"wrong"}}]},scope).reason,"model_mismatch");
});

test("all Grok routes use exact IDs and limits on independent Multi-ИИ calls; no fallback",async()=>{
 const messages=[{role:"user",content:"synthetic"}];
 for(const slug of ["grok-4","grok-4-1","grok-4-3","grok-4-7"]){
  let calls=0;
  const result=await callMultiProvider({modelId:slug,slug,family:"grok",messages,length:"short",transport:async(_key,payload)=>{
   calls++;assert.deepEqual(payload,{model:slug,messages,max_tokens:512,stream:false});
   return new Response(JSON.stringify({model:slug,choices:[{message:{content:"synthetic reply"}}]}),{status:200});
  }});
  assert.equal(result.ok,true,slug);assert.equal(calls,1);
 }
});

test("independent advance never queries memory using sibling replies or includes current-round shared memory",async()=>{
 const x=fixture(2);x.state.plan={...x.state.plan,discussionMode:"independent",sharePreviousRounds:true};x.state.previous=[{id:"old-history",role:"user",text:"old context"}];
 await advanceRound041({...x,roundId:"r",userId:"u",authorize:async()=>true,expectedIndex:0,reply:async({modelId})=>({ok:true,modelId,text:"SIBLING_SECRET"})});
 const query=[];let delivered=false;
 await advanceRound041({...x,roundId:"r",userId:"u",expectedIndex:1,authorize:async()=>true,memoryStore:{loadAuthorized:async p=>{query.push(p.query);return [{id:"memory1",text:"NEW_SIBLING_MEMORY",visibility:"shared",sourceMessageIds:["current-round"]}];}},reply:async({modelId,messages})=>{delivered=true;const combined=messages.map(m=>m.content).join("");assert.ok(!combined.includes("SIBLING_SECRET"));assert.ok(!combined.includes("NEW_SIBLING_MEMORY"));return {ok:true,modelId,text:"second independent"};}});
 assert.equal(delivered,true);assert.deepEqual(query,["Synthetic conversation"]);assert.equal(x.state.status,"completed");
});
