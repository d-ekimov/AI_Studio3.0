import test from "node:test";import assert from "node:assert/strict";
import {createSharedHistoryClient} from "./shared-history-client.mjs";
const owner="11111111-1111-4111-8111-111111111111",sid="11111111-1111-4111-8111-111111111112",id="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",batch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa90",item="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91",job="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa92";
const token="e30."+Buffer.from(JSON.stringify({sub:owner,role:"authenticated",session_id:sid})).toString("base64url")+".fixture";
const file={blob:new Blob(["synthetic"],{type:"text/plain"}),name:"fixture.txt",mime:"text/plain",ext:"txt",size:9};
const descriptor={item,name:file.name,mime:file.mime,size:file.size,state:"pending"};
function fixture(responder){const calls=[];return {calls,args:{supabaseUrl:"https://fixture.supabase.co",supabaseKey:"sb_publishable_fixture",auth:{getSession:async()=>({data:{session:{user:{id:owner},access_token:token}}})}},options:{enabled:true,fetcher:async(url,opt)=>{const body=opt.body instanceof Blob?opt.body:JSON.parse(opt.body);calls.push({url,body,headers:opt.headers});return Response.json(await responder(url,body));}}};}
test("canonical upload uses exact server ticket and raw bytes; provider takes only IDs",async()=>{const f=fixture((url)=>{
 if(url.endsWith("upload_for_chat_v2"))return {state:"not_found"};
 if(url.endsWith("upload_prepare_v2"))return {state:"prepared",batch,revision:2,items:[descriptor]};
 if(url.endsWith("shared-history-storage"))return {state:"received"};
 if(url.endsWith("upload_status_v2"))return {state:"ready",batch,revision:2,items:[{...descriptor,state:"received"}]};
 if(url.endsWith("turn_prepare_files_v2"))return {state:"prepared",revision:3};return {state:"settled",revision:4};
 });const c=await createSharedHistoryClient(f.args,f.options);const r=await c.sendFiles(id,1,"chatgpt","prompt",[file]);assert.equal(r.state,"settled");const raw=f.calls.find(x=>x.url.endsWith("shared-history-storage"));assert.equal(raw.headers["x-ravdic-upload-batch"],batch);assert.equal(raw.headers["x-ravdic-upload-item"],item);assert.equal(await raw.body.text(),"synthetic");assert.equal(f.calls[1].body.p_files[0].sha256.length,64);assert.equal(f.calls.at(-2).body.p_batch,batch);assert.deepEqual(Object.keys(f.calls.at(-1).body).sort(),["action","chatId","requestId"]);});
test("ready existing batch requires explicit reuse; cancellation uses exact cleanup ticket",async()=>{const f=fixture((url)=>url.endsWith("upload_for_chat_v2")?{state:"ready",batch,revision:2,items:[{...descriptor,state:"received"}]}:url.endsWith("upload_cancel_prepare_v2")?{state:"cancelling",batch,revision:2}:{state:"cancelled",revision:3});const c=await createSharedHistoryClient(f.args,f.options);assert.equal((await c.sendFiles(id,2,"chatgpt","prompt",[])).state,"upload_pending");assert.equal(f.calls.length,1);assert.equal((await c.cancelUpload(batch,false)).state,"consent_required");assert.equal((await c.cancelUpload(batch,true)).state,"cancelled");assert.deepEqual(f.calls.at(-1).body,{action:"shared-upload-cleanup",batch});});
test("research explicit prepare, exact start/readiness, only IDs forwarded to answer route",async()=>{const f=fixture((url,body)=>url.endsWith("research_prepare_v2")?{state:"research_pending",revision:2}:url.endsWith("/research")?body.action==="shared-start"?{state:"queued",researchId:job}:{state:"research_answer_pending",researchId:job,revision:3}:{state:"settled",revision:4});const c=await createSharedHistoryClient(f.args,f.options);assert.equal((await c.prepareResearch(id,1,"chatgpt","query","web",false)).state,"consent_required");assert.equal(f.calls.length,0);const r=await c.prepareResearch(id,1,"chatgpt","query","web",true);assert.equal(r.researchId,job);assert.deepEqual(f.calls[1].body,{action:"shared-start",chatId:id,requestId:r.request});assert.equal((await c.finishResearch(id,r.request)).state,"settled");assert.deepEqual(f.calls.at(-1).body,{action:"shared-chat-turn",chatId:id,requestId:r.request});});
test("new device discovers unresolved exact turn",async()=>{const f=fixture(()=>({state:"unknown",request:item,revision:3,model:"chatgpt",responseLength:"long",researchMode:"web",researchId:job}));const c=await createSharedHistoryClient(f.args,f.options);assert.equal((await c.pendingTurn(id)).request,item);assert.equal(f.calls[0].body.p_chat,id);});

test("combined file and research waits for verified batch, consent and ready job before generation",async()=>{
 const marker="ONLY_IN_FILE_BYTES",target={...file,blob:new Blob([marker],{type:"text/plain"}),size:marker.length};
 const desc={...descriptor,size:target.size};let exactRequest=null;
 const f=fixture((url,body)=>{
  if(url.endsWith("upload_for_chat_v2"))return {state:"not_found"};
  if(url.endsWith("upload_prepare_v2"))return {state:"prepared",batch,revision:2,items:[desc]};
  if(url.endsWith("shared-history-storage"))return {state:"received"};
  if(url.endsWith("upload_status_v2"))return {state:"ready",batch,revision:2,items:[{...desc,state:"received"}]};
  if(url.endsWith("research_prepare_files_v2")){exactRequest=body.p_request;assert.equal(body.p_batch,batch);assert.equal(body.p_query,"search question");assert.equal(body.p_confirmed,true);assert.equal(body.p_mode,"web");assert.equal(body.p_revision,2);assert.ok(!JSON.stringify(body).includes(marker));return {state:"research_pending",revision:3};}
  if(url.endsWith("/research")){assert.equal(body.requestId,exactRequest);assert.deepEqual(Object.keys(body).sort(),["action","chatId","requestId"]);return body.action==="shared-start"?{state:"queued",researchId:job}:{state:"research_answer_pending",researchId:job,revision:4};}
  assert.equal(body.action,"shared-chat-turn");assert.equal(body.requestId,exactRequest);return {state:"settled",revision:5};
 });
 const c=await createSharedHistoryClient(f.args,f.options);
 assert.equal((await c.sendFiles(id,1,"chatgpt","search question",[target],{researchMode:"web"})).state,"consent_required");
 assert.equal((await c.sendFiles(id,1,"grok-4.6","search question",[target],{researchMode:"web",confirmed:true})).state,"model_unavailable");
 assert.equal(f.calls.length,0);
 const r=await c.sendFiles(id,1,"chatgpt","search question",[target],{researchMode:"web",confirmed:true});
 assert.equal(r.preparedConfirmed,true);assert.equal(r.researchId,job);assert.equal(r.request,exactRequest);
 assert.equal(await f.calls.find(x=>x.url.endsWith("shared-history-storage")).body.text(),marker);
 assert.ok(!f.calls.some(x=>x.url.endsWith("/genapi")||x.url.endsWith("turn_prepare_files_v2")));
 const done=await c.finishResearch(id,r.request);assert.equal(done.state,"settled");assert.deepEqual(f.calls.at(-1).body,{action:"shared-chat-turn",chatId:id,requestId:r.request});
});
test("combined ready batch requires re-use and lost prepare cannot send a new request",async()=>{
 let prepareRequest;
 const f=fixture((url,body)=>{
  if(url.endsWith("upload_for_chat_v2"))return {state:"ready",batch,revision:2,items:[{...descriptor,state:"received"}]};
  if(url.endsWith("research_prepare_files_v2")){prepareRequest=body.p_request;throw Error("lost receipt");}
  if(url.endsWith("turn_status_v2")){assert.equal(body.p_request,prepareRequest);return {state:"research_pending",revision:3};}
  if(url.endsWith("/research")){assert.deepEqual(body,{action:"shared-start",chatId:id,requestId:prepareRequest});return {state:"queued",researchId:job};}
  throw Error("unexpected");
 });const c=await createSharedHistoryClient(f.args,f.options);
 assert.equal((await c.sendFiles(id,2,"chatgpt","question",[],{researchMode:"deep",confirmed:true})).state,"upload_pending");
 assert.equal(f.calls.length,1);
 const r=await c.sendFiles(id,2,"chatgpt","question",[],{researchMode:"deep",confirmed:true,useExisting:true});
 assert.equal(r.state,"queued");assert.equal(r.request,prepareRequest);assert.equal(f.calls.filter(x=>x.url.endsWith("research_prepare_files_v2")).length,1);assert.equal(f.calls.filter(x=>x.url.endsWith("/genapi")).length,0);
});

test("native rich upload and cleanup transport uses exact owner, batch, and fixed native routes",async()=>{
 const branch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa93",round="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa94",rq="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa95",models=["gpt-6-sol","gemini-3-7-flash"],ticket="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa96";let uploaded=false;
 const batchDto=()=>({state:uploaded?"ready":"prepared",batch,chatId:id,branchId:branch,roundId:round,modelIds:models,items:[{...descriptor,state:uploaded?"received":"pending"}]});
 const f=fixture((url,body)=>{
  if(url.endsWith("multi_041_upload_prepare_v3")){assert.equal(body.p_expected,owner);assert.deepEqual(body.p_models,models);assert.equal(body.p_round,round);assert.equal(body.p_request,rq);assert.equal(body.p_files[0].sha256.length,64);return batchDto();}
  if(url.endsWith("multi_041_upload_status_v2")||url.endsWith("multi_041_upload_for_branch_v2"))return batchDto();
  if(url.endsWith("shared-native-multi-storage")){uploaded=true;return {state:"received"};}
  if(url.endsWith("multi_041_pending_uploads_v2"))return {state:"ready",rows:[batchDto()],next_after:null};
  if(url.endsWith("multi_041_cleanup_prepare_v2")){assert.equal(body.p_confirmed,true);assert.equal(body.p_batch,batch);return {state:"deleting",ticket};}
  if(url.endsWith("/genapi")){assert.deepEqual(body,{action:"multi-cleanup-run",clientControlsVersion:1,ticket});return {state:"deleted"};}
  throw Error("unexpected");
 });const c=await createSharedHistoryClient(f.args,f.options);
 assert.equal((await c.nativeUploadPrepare(id,branch,round,rq,[file],["gpt-6-sol","grok-4-6"])).state,"model_unavailable");assert.equal(f.calls.length,0);
 assert.equal((await c.nativeUploadPrepare(id,branch,round,rq,[file],models)).state,"prepared");assert.equal((await c.nativeUploadReady(batch,[file])).state,"ready");
 const raw=f.calls.find(x=>x.url.endsWith("shared-native-multi-storage"));assert.equal(await raw.body.text(),"synthetic");assert.equal(raw.headers["x-ravdic-upload-batch"],batch);assert.equal(raw.headers["x-ravdic-upload-item"],item);
 assert.equal((await c.nativePendingUploads())[0].roundId,round);assert.equal((await c.nativeCleanupPrepare(id,batch,rq,false)).state,"consent_required");assert.equal((await c.nativeCleanupPrepare(id,batch,rq,true)).ticket,ticket);assert.equal((await c.nativeCleanupRun(ticket)).state,"deleted");
});
