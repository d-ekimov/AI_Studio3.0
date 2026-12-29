import test from "node:test";import assert from "node:assert/strict";import {readFile} from "node:fs/promises";
import {patchNativeMultiGroundedGateway} from "./shared-native-multi-grounded-gateway-patch.mjs";
import {patchNativeMultiResearchBindingGateway} from "./shared-native-multi-research-binding-gateway-patch.mjs";
import {patchNativeMultiAttachmentGateway} from "./shared-native-multi-attachment-gateway-patch.mjs";
import {patchNativeMultiAttachmentBindingGateway} from "./shared-native-multi-binding-gateway-patch.mjs";
import {patchNativeMultiCleanupGateway} from "./shared-native-multi-cleanup-gateway-patch.mjs";
import {patchNativeMultiRichHistoryGateway} from "./shared-native-multi-rich-history-gateway-patch.mjs";
import {patchNativeMultiRichCapabilitiesGateway} from "./shared-native-multi-rich-capability-patch.mjs";

import {patchNativeMultiResearchCleanupGateway} from "./shared-native-multi-research-cleanup-gateway-patch.mjs";

import {createOwnerRuntime041,publicRoundForClient,advanceRound041} from "../../supabase/functions/genapi/multi-041.mjs";
import {patchNativeMultiResearchHistoryGateway} from "./shared-native-multi-research-history-gateway-patch.mjs";
import {patchMultiCreate} from "./shared-multi-bridge-patch.mjs";
import {patchNativeMultiRichSnapshot} from "./shared-native-multi-rich-snapshot-patch.mjs";
import {patchNativeMultiResearchSnapshot} from "./shared-native-multi-research-snapshot-patch.mjs";
const owner="11111111-1111-4111-8111-111111111111",round="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052",job="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab057",session="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81",chat="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050",branch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab051";
const rich={id:round,userId:owner,plan:{participants:[],researchMode:"web"},replies:[],currentIndex:0,status:"ready"};
test("current research and prior research metadata both require explicit history capability before provider",async()=>{
 assert.throws(()=>publicRoundForClient(rich,false),/client_upgrade_required/);
 const plain={...rich,plan:{participants:[]},previous:[{research_job_id:job,citations:[]}]};
 assert.throws(()=>publicRoundForClient(plain,false),/client_upgrade_required/);assert.equal(publicRoundForClient(plain,false,1).id,round);
 let claims=0;await assert.rejects(advanceRound041({store:{load:async()=>rich,claim:async()=>claims++},userId:owner,roundId:round}),/client_upgrade_required/);assert.equal(claims,0);
});
test("history negotiation and exact restore preserve citation descriptors and session",async()=>{
 const calls=[],citation={source_id:"fixture",label:"S1",url:"https://fixture.invalid",title:"Fixture",quote:"synthetic source"};const row={id:round,sequence_no:2,role:"assistant",research_job_id:job,citations:[citation],attachments:[]};
 const runtime=createOwnerRuntime041({rpc:async(name,args)=>{calls.push([name,args]);if(name==="multi_041_research_capabilities_v3")return {data:{researchHistoryVersion:1,nativeResearch:false,researchModels:["gpt-6-sol"]}};if(name==="multi_041_research_history_required_v3")return {data:true};if(name==="multi_041_restore_research_v3")return {data:[row]};throw Error(name);}},k=>k==="GENAPI_MULTI_OWNER_DIRECT"?"true":owner);
 assert.equal((await runtime.researchCapabilities({userId:owner,session,aal:"aal2"})).nativeResearch,false);
 assert.equal(await runtime.requiresResearchHistory({userId:owner,chatId:chat,branchId:branch}),true);
 const page=await runtime.restoreResearchMessages({userId:owner,session,aal:"aal2",chatId:chat,branchId:branch});assert.deepEqual(page.messages,[row]);assert.equal(page.nextBefore,null);
 assert.deepEqual(calls.at(-1),["multi_041_restore_research_v3",{p_owner:owner,p_session:session,p_aal:"aal2",p_chat:chat,p_branch:branch,p_before:null,p_limit:21}]);
});
test("exact actual gateway and next-round SQL patch compose research history negotiation",async()=>{
 const src=await readFile(new URL("../../supabase/functions/genapi/index.ts",import.meta.url),"utf8");
 const prior=patchNativeMultiResearchCleanupGateway(patchNativeMultiGroundedGateway(patchNativeMultiResearchBindingGateway(patchNativeMultiRichCapabilitiesGateway(patchNativeMultiRichHistoryGateway(patchNativeMultiCleanupGateway(patchNativeMultiAttachmentBindingGateway(patchNativeMultiAttachmentGateway(src))))))));
 const p=patchNativeMultiResearchHistoryGateway(prior);assert.match(p,/multi-restore-research/);assert.match(p,/researchHistoryVersion!==1/);assert.match(p,/requiresResearchHistory/);assert.throws(()=>patchNativeMultiResearchHistoryGateway(p));
 const d=await readFile(new URL("../../supabase/drafts/041_multi_stabilization.sql",import.meta.url),"utf8"),a=d.indexOf("create or replace function public.multi_041_create("),b=d.indexOf("create or replace function public.multi_041_step(",a);
 const q=patchNativeMultiResearchSnapshot(patchNativeMultiRichSnapshot(patchMultiCreate(d.slice(a,b))));assert.match(q,/multi_shared_research_rows_v3/);assert.match(q,/research_job_id/);assert.match(q,/citations/);
});
