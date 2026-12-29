import test from "node:test";import assert from "node:assert/strict";import {readFile,writeFile} from "node:fs/promises";
import {patchNativeMultiGroundedGateway} from "./shared-native-multi-grounded-gateway-patch.mjs";
import {patchNativeMultiResearchBindingGateway} from "./shared-native-multi-research-binding-gateway-patch.mjs";
import {patchNativeMultiAttachmentGateway} from "./shared-native-multi-attachment-gateway-patch.mjs";
import {patchNativeMultiAttachmentBindingGateway} from "./shared-native-multi-binding-gateway-patch.mjs";
import {patchNativeMultiCleanupGateway} from "./shared-native-multi-cleanup-gateway-patch.mjs";
import {patchNativeMultiRichHistoryGateway} from "./shared-native-multi-rich-history-gateway-patch.mjs";
import {patchNativeMultiRichCapabilitiesGateway} from "./shared-native-multi-rich-capability-patch.mjs";
import {patchNativeMultiResearchCleanupGateway} from "./shared-native-multi-research-cleanup-gateway-patch.mjs";
import {patchNativeMultiResearchHistoryGateway} from "./shared-native-multi-research-history-gateway-patch.mjs";
import {patchNativeProjectGateway} from "./shared-native-project-gateway-patch.mjs";
import {participantMessages,planRound} from "../../supabase/functions/genapi/multi-plan.mjs";
import {createOwnerRuntime041,publicRoundForClient,advanceRound041} from "../../supabase/functions/genapi/multi-041.mjs";
const owner="11111111-1111-4111-8111-111111111111",round="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052",job="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab057",session="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81",chat="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050",branch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab051",project="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01";
const snapshot={version:3,workspaceRevision:2,project:{id:project,name:"Project",description:"PRIVATE_NATIVE_PROJECT",notes:"Frozen",instructions:"Context",archived:false,state:"idea"},tasks:[{id:job,title:"Task",description:"",tag:"",done:false,priority:2,deadline:"2027-01-03"}]};
const participants=[{modelId:"gpt-6-sol",name:"GPT",role:"",tone:"",instructions:"",privateMemory:"",length:"long",avatar:"model"},{modelId:"gemini-3-7-flash",name:"Gemini",role:"",tone:"",instructions:"",privateMemory:"",length:"long",avatar:"model"}];
const plan={participants,prompt:"typed question",historyMode:"standard",sharePreviousRounds:true,discussionMode:"independent"},rich={id:round,userId:owner,chatId:chat,branchId:branch,plan:{...plan,projectContext:snapshot},previous:[],status:"ready",steps:[],replies:[],currentIndex:0};
test("project context only as bounded server model material, never raw plan input or independent sibling reply",()=>{
 assert.throws(()=>planRound({...plan,projectContext:snapshot},()=>owner,owner),/invalid_project_context/);
 const messages=participantMessages(rich.plan,1,[{modelId:"gpt-6-sol",text:"SIBLING_PRIVATE",index:0}],[],[],true,{}),joined=messages.map(x=>x.content).join("");
 assert.ok(joined.includes("PRIVATE_NATIVE_PROJECT"));assert.ok(joined.includes("typed question"));assert.ok(!joined.includes("SIBLING_PRIVATE"));
 const previous=[{id:round,role:"user",text:"earlier",project_context:snapshot}];
 assert.ok(participantMessages(plan,0,[],previous).map(x=>x.content).join("").includes("PRIVATE_NATIVE_PROJECT"));
 assert.ok(!participantMessages({...plan,sharePreviousRounds:false},0,[],previous).map(x=>x.content).join("").includes("PRIVATE_NATIVE_PROJECT"));
 assert.throws(()=>participantMessages({...plan,projectContext:{...snapshot,workspaceRevision:-1}},0,[]),/invalid_project_context/);
});
test("current or historical project requires new protocol before any claim or response",async()=>{
 assert.throws(()=>publicRoundForClient(rich,false,1),/client_upgrade_required/);
 assert.throws(()=>publicRoundForClient(rich,true,1,1),/client_upgrade_required/);
 assert.deepEqual(publicRoundForClient(rich,false,1,1).projectContext,snapshot);
 assert.throws(()=>publicRoundForClient({...rich,plan,previous:[{project_context:snapshot}]},false,1),/client_upgrade_required/);
 let claims=0;await assert.rejects(advanceRound041({store:{load:async()=>rich,claim:async()=>claims++},userId:owner,roundId:round,researchHistoryVersion:1}),/client_upgrade_required/);assert.equal(claims,0);
});
test("verified create service binds identity, version, typed query and batch; scope conflict cannot create provider",async()=>{
 const calls=[];let state="created",returned=rich;const runtime=createOwnerRuntime041({rpc:async(name,args)=>{calls.push([name,args]);if(name==="multi_041_project_capabilities_v4")return {data:{projectHistoryVersion:1,nativeProject:true}};if(name==="multi_041_create_project_v4")return {data:{state,roundId:round,projectId:project,workspaceRevision:2}};if(name==="multi_041_step")return {data:[{id:round,user_id:owner,chat_id:chat,branch_id:branch,plan:returned.plan,previous:[],replies:[],status:"ready",steps:[],step_cursor:0}]};throw Error(name);}},k=>k==="GENAPI_MULTI_OWNER_DIRECT"?"true":owner);
 const args={userId:owner,session,aal:"aal2",chatId:chat,branchId:branch,roundId:round,projectId:project,workspaceRevision:2,plan,confirmed:true};
 assert.equal((await runtime.projectCapabilities(args)).nativeProject,true);const r=await runtime.createRoundProject(args);assert.deepEqual(r.plan.projectContext,snapshot);const rpc=calls.find(x=>x[0]==="multi_041_create_project_v4")[1];assert.equal(rpc.p_project,project);assert.equal(rpc.p_workspace_revision,2);assert.equal(rpc.p_plan.prompt,"typed question");assert.ok(!Object.hasOwn(rpc.p_plan,"projectContext"));
 state="workspace_conflict";const before=calls.length;await assert.rejects(runtime.createRoundProject(args),/workspace_conflict/);assert.equal(calls.length,before+1);
 state="created";returned={...rich,plan:{...rich.plan,projectContext:{...snapshot,workspaceRevision:3}}};await assert.rejects(runtime.createRoundProject(args),/round_scope_mismatch/);
});
test("restore returns exact canonical card, wrong role is rejected",async()=>{
 let row={id:round,sequence_no:1,role:"user",content:"typed",attachments:[],citations:[],research_job_id:null,project_context:snapshot};
 const runtime=createOwnerRuntime041({rpc:async(name)=>{if(name==="multi_041_restore_project_v4")return {data:[row]};throw Error(name);}},k=>k==="GENAPI_MULTI_OWNER_DIRECT"?"true":owner);
 const args={userId:owner,session,aal:"aal2",chatId:chat,branchId:branch};assert.deepEqual((await runtime.restoreProjectMessages(args)).messages,[row]);row={...row,role:"assistant"};await assert.rejects(runtime.restoreProjectMessages(args),/storage_unavailable/);
});
test("exact actual gateway patch composes after all existing rich and research patches",async()=>{
 const src=await readFile(new URL("../../supabase/functions/genapi/index.ts",import.meta.url),"utf8");
 const prior=patchNativeMultiResearchHistoryGateway(patchNativeMultiResearchCleanupGateway(patchNativeMultiGroundedGateway(patchNativeMultiResearchBindingGateway(patchNativeMultiRichCapabilitiesGateway(patchNativeMultiRichHistoryGateway(patchNativeMultiCleanupGateway(patchNativeMultiAttachmentBindingGateway(patchNativeMultiAttachmentGateway(src)))))))));
 const out=patchNativeProjectGateway(prior);assert.match(out,/multi-create-project/);assert.match(out,/multi-restore-project/);assert.match(out,/projectHistoryVersion:body.projectHistoryVersion/);assert.match(out,/requiresProjectHistory/);assert.throws(()=>patchNativeProjectGateway(out));
 await writeFile("/tmp/native-project-gateway-syntax.mjs",out,"utf8");
});
