import test from "node:test";import assert from "node:assert/strict";
import {hydrateAttachments} from "../../supabase/functions/genapi/attachments.mjs";
import {groundedChat} from "../../supabase/functions/_shared/grounded-chat.mjs";
import {canonicalTextTurn} from "./shared-canonical-text-gate.mjs";
const owner="11111111-1111-4111-8111-111111111111",chat="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",request="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03",session="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81",claim="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa83",job="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa84",path=owner+"/chat/"+chat+"/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa85.txt";
const marker="FILE_BYTES_MARKER_NOT_IN_QUERY",q="Verify claims with web sources",bytes=new TextEncoder().encode(marker);
const auth="Bearer e30."+Buffer.from(JSON.stringify({sub:owner,role:"authenticated",session_id:session,aal:"aal2",exp:Math.floor(Date.now()/1000)+3600})).toString("base64url")+".fixture";
const json=x=>Response.json(x);const env=k=>k==="SUPABASE_URL"?"https://fixture.invalid":"local-fixture-key";
test("combined actual hydrator and grounded answer route pass file bytes and sources to draft, settle once",async()=>{
 let providerCalls=0,settlements=0,plain=0,read=0;const receipts=[];
 const sourceText="The reference threshold is 256 MB.";
 const fetcher=async(url,opt)=>{
  if(url.startsWith("https://fixture.invalid/rest/v1/ai_chats?"))return json([{id:chat}]);
  if(url.endsWith("/storage/v1/object/authenticated/chat-attachments/"+path)){read++;return new Response(bytes);}
  if(url.includes("research_jobs?")){assert.ok(url.includes("user_id=eq."+owner));return json([{id:job,user_id:owner,status:"ready",mode:"web",query:q,analysis:""}]);}
  if(url.includes("rpc/research_answer_claim")){assert.deepEqual(JSON.parse(opt.body),{p_job:job,p_request:request,p_model:"chatgpt"});return json({id:"receipt",claimed:true,status:"requested"});}
  if(url.includes("research_sources?"))return json([{id:"stored-source",label:"S1",url:"https://fixture.invalid/source",title:"Threshold",status:"extracted",content:sourceText}]);
  if(url.includes("research_calls?")){receipts.push(JSON.parse(opt.body));return json([]);}
  throw Error("unexpected path");
 };
 const provider=async payload=>{
  providerCalls++;const str=JSON.stringify(payload.messages);
  if(providerCalls===1){assert.ok(str.includes(marker));assert.ok(str.includes(sourceText));assert.ok(str.includes(q));}
  else {assert.equal(str.includes(marker),false);assert.ok(str.includes("256 MB"));}
  return {choices:[{message:{content:providerCalls===1?JSON.stringify({sections:[{heading:"Evidence",claims:[{text:"The threshold is 256 MB.",evidence:[{source_id:"S1",quote:"threshold is 256 MB"}]}]}]}):'{"supported":[true]}'}}]};
 };
 const args={body:{action:"shared-chat-turn",chatId:chat,requestId:request},user:{id:owner},authorization:auth,store:{
  status:async()=>({state:"prepared",revision:4,model:"chatgpt",responseLength:"long",researchMode:"web",researchId:job}),
  claim:async()=>({state:"admitted",model:"chatgpt",responseLength:"long",researchId:job,claim,messages:[{role:"user",content:q,attachments:[{path,name:"fixture.txt",mime:"text/plain",size:bytes.length}]}]}),
  settleGrounded:async()=>{settlements++;assert.equal(receipts[0].status,"succeeded");assert.equal(receipts[0].result.citations[0].source_id,"stored-source");return {state:"settled",revision:5};},
  settle:async()=>{plain++;return {state:"cancelled",revision:5};}},
  selectModel:()=>({id:"fixture",alias:"chatgpt"}),makePayload:async(messages,model)=>({messages:await hydrateAttachments(messages,model.alias,{userId:owner,supabaseUrl:"https://fixture.invalid",supabaseKey:"fixture",authorization:auth,fetcher})}),
  runProvider:async()=>{plain++;throw Error("must not dispatch generic");},
  runGrounded:(payload,model,turn)=>groundedChat({body:{researchId:turn.researchId,answerRequestId:turn.request,model:model.alias},user:{id:owner},env,fetcher,provider,messages:payload.messages})};
 assert.deepEqual(await canonicalTextTurn(args),{state:"settled",revision:5,modelId:"fixture"});assert.equal(read,1);assert.equal(providerCalls,2);assert.equal(settlements,1);assert.equal(plain,0);
});
