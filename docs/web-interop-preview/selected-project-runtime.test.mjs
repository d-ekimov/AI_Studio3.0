import test from "node:test";import assert from "node:assert/strict";
import {canonicalNativeProjectContext,canonicalProjectSelection,sameProjectSelection} from "../../supabase/functions/genapi/native-project-context.mjs";
import {participantMessages} from "../../supabase/functions/genapi/multi-plan.mjs";
import {createOwnerRuntime041} from "../../supabase/functions/genapi/multi-041.mjs";
import {createSharedHistoryClient} from "../../shared-history-client.mjs";
import {readFile} from "node:fs/promises";
const owner="11111111-1111-4111-8111-111111111111",session="11111111-1111-4111-8111-111111111112",chat="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01",branch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02",round="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03",project="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04",memory="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa05",message="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa06";
const selection={fields:["description"],taskIds:[],memoryIds:[memory]},snapshot={version:4,workspaceRevision:2,project:{id:project,name:"Project",archived:false,state:"idea",description:"SELECTED_DESC"},selection,tasks:[],memories:[{id:memory,title:"Selected memory",content:"PRIVATE_SELECTED_MEMORY",pinned:false}]};
const participants=[{modelId:"gpt-6-sol",name:"GPT",role:"",tone:"",instructions:"",privateMemory:"",length:"long",avatar:"model"},{modelId:"gemini-3-7-flash",name:"Gemini",role:"",tone:"",instructions:"",privateMemory:"",length:"long",avatar:"model"}];
const plan={participants,prompt:"typed",historyMode:"standard",sharePreviousRounds:true,discussionMode:"independent"};
test("selected snapshot matches exact IDs and fields, never silently accepts extra memory or text",()=>{
 assert.deepEqual(canonicalNativeProjectContext(snapshot),snapshot);assert.ok(sameProjectSelection(selection,{...selection}));
 assert.throws(()=>canonicalProjectSelection({...selection,memoryIds:[memory,memory]}),/invalid_project_selection/);
 assert.throws(()=>canonicalNativeProjectContext({...snapshot,project:{...snapshot.project,notes:"NOT_SELECTED"}}),/invalid_project_context/);
 assert.throws(()=>canonicalNativeProjectContext({...snapshot,memories:[]}),/invalid_project_context/);
 const messages=participantMessages({...plan,projectContext:snapshot},0,[],[]);assert.ok(messages.some(x=>x.content.includes("PRIVATE_SELECTED_MEMORY")));assert.ok(!messages.some(x=>x.content.includes("NOT_SELECTED")));
});
test("native selected project uses v5 RPC with explicit selection and checks frozen card",async()=>{
 const calls=[];const runtime=createOwnerRuntime041({rpc:async(name,args)=>{calls.push([name,args]);if(name==="multi_041_create_project_v5")return {data:{state:"created",roundId:round,projectId:project,workspaceRevision:2}};if(name==="multi_041_step")return {data:[{id:round,user_id:owner,chat_id:chat,branch_id:branch,plan:{...plan,projectContext:snapshot},previous:[],status:"ready",steps:[],replies:[],step_cursor:0}]};throw Error(name);}},k=>k==="GENAPI_MULTI_OWNER_DIRECT"?"true":owner);
 const r=await runtime.createRoundProject({userId:owner,session,aal:"aal2",chatId:chat,branchId:branch,roundId:round,projectId:project,workspaceRevision:2,selection,plan,confirmed:true});
 assert.deepEqual(r.plan.projectContext,snapshot);assert.deepEqual(calls[0][1].p_selection,selection);assert.equal(calls[0][1].p_plan.prompt,"typed");assert.ok(!Object.hasOwn(calls[0][1].p_plan,"projectContext"));
});
test("ordinary selected RPC sends only selection, exact frozen verified v4 card",async()=>{
 const token="x."+Buffer.from(JSON.stringify({sub:owner,session_id:session,role:"authenticated"})).toString("base64url")+".x";
 const calls=[],ids=[round,message];const content="typed\n\n[AI_STUDIO_PROJECT_V1]\n"+JSON.stringify(snapshot);
 const c=await createSharedHistoryClient({auth:{getSession:async()=>({data:{session:{user:{id:owner},access_token:token}}})},supabaseUrl:"https://fixture.supabase.co",supabaseKey:"sb_publishable_fixture"},{enabled:true,newId:()=>ids.shift(),fetcher:async(url,opt)=>{const body=JSON.parse(opt.body);calls.push([url,body]);if(url.endsWith("capability_v3"))return Response.json({version:3,enabled:true});if(url.endsWith("capability_v4"))return Response.json({version:4,enabled:true,memoryEnabled:true});if(url.endsWith("prepare_v4"))return Response.json({state:"prepared",revision:2});if(url.endsWith("/genapi"))return Response.json({state:"completed",revision:3});if(url.endsWith("context_read_v3"))return Response.json({state:"ready",cards:[{messageId:message,projectId:project,workspaceRevision:2,text:"typed",snapshot}]});throw Error(url);}});
 const r=await c.sendProject(chat,1,"chatgpt","typed",{id:project,revision:2,selection},{confirmed:true});
 assert.equal(r.preparedConfirmed,true);const prepare=calls.find(([url])=>url.endsWith("prepare_v4"))[1];assert.deepEqual(prepare.p_selection,selection);assert.ok(!JSON.stringify(prepare).includes("PRIVATE_SELECTED_MEMORY"));
 const cards=await c.projectCards(chat,[{id:message,role:"user",content}]);assert.deepEqual(cards.get(message).snapshot,snapshot);
});
test("normal web chooser selects explicit fields, task and memory ids, not text",async()=>{const s=await readFile(new URL("../../app.js",import.meta.url),"utf8");assert.match(s,/setupProjectSelectionPanel/);assert.match(s,/memoryIds:memoryChecks.filter/);assert.match(s,/client.projectSelectionCapability/);assert.match(s,/s.memories\?\?\[\]/);});
