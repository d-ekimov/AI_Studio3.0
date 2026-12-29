import test from "node:test";import assert from "node:assert/strict";import {readFile} from "node:fs/promises";
import {patchNativeMultiGroundedGateway} from "./shared-native-multi-grounded-gateway-patch.mjs";
import {patchNativeMultiResearchBindingGateway} from "./shared-native-multi-research-binding-gateway-patch.mjs";
import {patchNativeMultiAttachmentGateway} from "./shared-native-multi-attachment-gateway-patch.mjs";
import {patchNativeMultiAttachmentBindingGateway} from "./shared-native-multi-binding-gateway-patch.mjs";
import {patchNativeMultiCleanupGateway} from "./shared-native-multi-cleanup-gateway-patch.mjs";
import {patchNativeMultiRichHistoryGateway} from "./shared-native-multi-rich-history-gateway-patch.mjs";
import {patchNativeMultiRichCapabilitiesGateway} from "./shared-native-multi-rich-capability-patch.mjs";

import {createOwnerRuntime041,publicRound} from "../../supabase/functions/genapi/multi-041.mjs";
import {patchNativeMultiResearchCleanupGateway} from "./shared-native-multi-research-cleanup-gateway-patch.mjs";
import {runDeleteTicket} from "./shared-delete-worker.mjs";
const owner="11111111-1111-4111-8111-111111111111",round="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052",job="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab057",session="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81",ticket="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab058";
test("native research confirmed cancel exact owner/session and durable cancelled state; no generic retry",async()=>{
 const calls=[];const runtime=createOwnerRuntime041({rpc:async(name,args)=>{calls.push([name,args]);if(name==="multi_041_research_cancel_v2")return {data:{state:"cancellation_pending",researchId:job,researchStatus:"running"}};if(name==="multi_041_step")return {data:[{id:round,user_id:owner,plan:{participants:[],researchMode:"web"},replies:[],steps:[],step_cursor:0,status:"stopped",reason:"owner_stopped"}]};if(name==="multi_041_research_status_v2")return {data:{researchId:job,researchStatus:"running",researchCancelRequested:true}};throw Error("unexpected rpc");}},key=>key==="GENAPI_MULTI_OWNER_DIRECT"?"true":owner);
 await assert.rejects(runtime.cancelResearch({userId:owner,session,aal:"aal2",roundId:round,confirmed:false}));assert.equal(calls.length,0);
 const view=publicRound(await runtime.cancelResearch({userId:owner,session,aal:"aal2",roundId:round,confirmed:true}));
 assert.deepEqual(calls[0],["multi_041_research_cancel_v2",{p_owner:owner,p_session:session,p_aal:"aal2",p_round:round,p_confirmed:true}]);
 assert.equal(view.researchCancelState,"cancellation_pending");assert.equal(view.researchCancelRequested,true);assert.equal(view.canResume,false);
});
test("research-pending cleanup never calls Storage or finalize",async()=>{
 const events=[],result=await runDeleteTicket({owner,ticket,kind:"multi",store:{plan:async()=>({state:"research_pending"}),ack:async()=>events.push("ack"),finalize:async()=>events.push("finalize")},storage:{remove:async()=>events.push("remove"),absence:async()=>events.push("absence")}});
 assert.equal(result.state,"research_pending");assert.deepEqual(events,[]);
});
test("exact native gateway composes cancellation without widening old routes",async()=>{
 const source=await readFile(new URL("../../supabase/functions/genapi/index.ts",import.meta.url),"utf8");
 const prior=patchNativeMultiGroundedGateway(patchNativeMultiResearchBindingGateway(patchNativeMultiRichCapabilitiesGateway(patchNativeMultiRichHistoryGateway(patchNativeMultiCleanupGateway(patchNativeMultiAttachmentBindingGateway(patchNativeMultiAttachmentGateway(source)))))));
 const patched=patchNativeMultiResearchCleanupGateway(prior);assert.match(patched,/body.action==="multi-research-cancel"/);assert.match(patched,/multiRuntime.cancelResearch/);assert.match(patched,/body.confirmed!==true/);assert.throws(()=>patchNativeMultiResearchCleanupGateway(patched));
});
