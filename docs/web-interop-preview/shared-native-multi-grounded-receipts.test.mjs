import test from "node:test";import assert from "node:assert/strict";import {readFile} from "node:fs/promises";
import {advanceRound041} from "../../supabase/functions/genapi/multi-041.mjs";
import {groundedChat} from "../../supabase/functions/_shared/grounded-chat.mjs";
import {patchNativeMultiGroundedStep} from "./shared-native-multi-grounded-step-patch.mjs";
import {patchNativeMultiGroundedGateway} from "./shared-native-multi-grounded-gateway-patch.mjs";
import {patchNativeMultiResearchBindingGateway} from "./shared-native-multi-research-binding-gateway-patch.mjs";
import {patchNativeMultiAttachmentGateway} from "./shared-native-multi-attachment-gateway-patch.mjs";
import {patchNativeMultiAttachmentBindingGateway} from "./shared-native-multi-binding-gateway-patch.mjs";
import {patchNativeMultiCleanupGateway} from "./shared-native-multi-cleanup-gateway-patch.mjs";
import {patchNativeMultiRichHistoryGateway} from "./shared-native-multi-rich-history-gateway-patch.mjs";
import {patchNativeMultiRichCapabilitiesGateway} from "./shared-native-multi-rich-capability-patch.mjs";
const owner="11111111-1111-4111-8111-111111111111",chat="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050",branch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab051",roundId="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab052",attemptId="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab053",job="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab057";
const marker="FILE_BYTES_ONLY_NATIVE",source="The reference threshold is 256 MB.";
test("actual groundedChat accepts trusted exact native claim, preserves source citations and bounds model output",async()=>{
 const events=[],receipts=[];let calls=0;
 const env=k=>k==="SUPABASE_URL"?"https://fixture.invalid":"fixture-key";
 const fetcher=async(url,opt)=>{
  if(url.includes("research_jobs?"))return Response.json([{id:job,user_id:owner,status:"ready",mode:"web",query:"fixture",analysis:""}]);
  if(url.includes("rpc/research_answer_claim"))throw Error("generic native claim forbidden");
  if(url.includes("research_sources?"))return Response.json([{id:"source-id",label:"S1",url:"https://fixture.invalid/source",title:"Threshold",status:"extracted",content:source}]);
  if(url.includes("research_calls?")){receipts.push(JSON.parse(opt.body));return Response.json([]);}throw Error(url);
 };
 const provider=async payload=>{calls++;events.push(calls===1?"draft":"verify");assert.equal(payload.max_tokens,calls===1?512:4096);if(calls===1){assert.ok(JSON.stringify(payload.messages).includes(marker));assert.ok(JSON.stringify(payload.messages).includes(source));}
 return {choices:[{message:{content:calls===1?JSON.stringify({sections:[{heading:"Evidence",claims:[{text:"The threshold is 256 MB.",evidence:[{source_id:"S1",quote:"threshold is 256 MB"}]}]}]}):'{"supported":[true]}'}}]};};
 const r=await groundedChat({body:{researchId:job,answerRequestId:roundId,model:"chatgpt"},user:{id:owner},env,fetcher,provider,messages:[{role:"user",content:marker}],maxOutputTokens:512,claimReceipt:async({job:j,model,requestId})=>{events.push("claim");assert.equal(j.id,job);assert.equal(model,"chatgpt");assert.equal(requestId,roundId);return {id:"receipt",claimed:true,status:"requested"};}});
 assert.deepEqual(events,["claim","draft","verify"]);assert.equal(r.citations[0].source_id,"source-id");assert.equal(receipts[0].status,"succeeded");assert.equal(receipts[0].result.research_job_id,job);
});
function fixture({ready=true,lost=false}={}){const events=[];let loads=0;const participants=[{modelId:"gpt-6-sol",length:"long"},{modelId:"gemini-3-7-flash",length:"short"}],round={id:roundId,userId:owner,chatId:chat,branchId:branch,status:"ready",currentIndex:0,replies:[],previous:[],plan:{participants,historyMode:"standard",sharePreviousRounds:true,prompt:"question",researchMode:"web"}};
 const args={roundId,userId:owner,researchHistoryVersion:1,expectedIndex:0,store:{load:async()=>{loads++;return lost&&loads>1?{...round,status:"completed",currentIndex:1}:round;},claim:async()=>{events.push("claim");return {attemptId};},sent:async()=>{events.push("sent");return round;},fail:async()=>{events.push("fail");return round;},receive:async()=>{events.push("receive");return round;},finish:async()=>({...round,status:"completed"})},
 authorize:async()=>true,reply:async()=>{throw Error("generic provider must never run");},researchReady:async()=>({researchId:job,researchStatus:ready?"ready":"running"}),runGrounded:async p=>{events.push("grounded");assert.equal(p.attemptId,attemptId);assert.equal(p.researchInfo.researchId,job);if(lost)throw Error("lost reply");return {ok:true,modelId:"gpt-6-sol",text:"verified",researchId:job,citations:[]};}};return {args,round,events};}
test("native research never claims before material is ready; ready uses grounded only; lost receipt status recovered without provider retry",async()=>{
 const waiting=fixture({ready:false});assert.equal((await advanceRound041(waiting.args)).researchStatus,"running");assert.deepEqual(waiting.events,[]);
 const f=fixture();assert.equal((await advanceRound041(f.args)).status,"completed");assert.deepEqual(f.events,["claim","sent","grounded","receive"]);
 const lost=fixture({lost:true});assert.equal((await advanceRound041(lost.args)).status,"completed");assert.deepEqual(lost.events,["claim","sent","grounded"]);
});
test("actual native step patch derives response from durable receipt and status recovery; gateway composes exact native claim",async()=>{
 const d=await readFile(new URL("../../supabase/drafts/041_multi_stabilization.sql",import.meta.url),"utf8"),a=d.indexOf("create or replace function public.multi_041_step("),b=d.indexOf("create or replace function public.multi_041_list(",a),p=patchNativeMultiGroundedStep(d.slice(a,b));assert.match(p,/native_multi_grounded_receipt/);assert.match(p,/reconciled_exact_receipt/);assert.match(p,/research_job_id,citations/);
 const src=await readFile(new URL("../../supabase/functions/genapi/index.ts",import.meta.url),"utf8");const earlier=patchNativeMultiResearchBindingGateway(patchNativeMultiRichCapabilitiesGateway(patchNativeMultiRichHistoryGateway(patchNativeMultiCleanupGateway(patchNativeMultiAttachmentBindingGateway(patchNativeMultiAttachmentGateway(src))))));const g=patchNativeMultiGroundedGateway(earlier);assert.match(g,/claimResearchAnswer/);assert.match(g,/maxOutputTokens:cap/);assert.throws(()=>patchNativeMultiGroundedGateway(g));
});
