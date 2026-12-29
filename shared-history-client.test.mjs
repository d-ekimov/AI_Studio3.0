import test from "node:test";import assert from "node:assert/strict";
import {createSharedHistoryClient} from "./shared-history-client.mjs";
const owner="11111111-1111-4111-8111-111111111111",sid="11111111-1111-4111-8111-111111111112",id="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",rq="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa82",mid="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa83";const t="2026-12-29T12:00:00Z";
const sess=(o=owner)=>({user:{id:o},access_token:"e30."+Buffer.from(JSON.stringify({sub:o,role:"authenticated",session_id:sid})).toString("base64url")+".fixture"});
const meta={id,title:"synthetic",model:"fixture",created_at:t,updated_at:t};
function fixture(responder){let current=sess(),calls=[],ids=[rq,mid];return {calls,setSession:s=>{current=s},args:{supabaseUrl:"https://fixture.supabase.co",supabaseKey:"sb_publishable_fixture",auth:{getSession:async()=>({data:{session:current}})}},options:{enabled:true,newId:()=>ids.shift()||crypto.randomUUID(),fetcher:async(url,opt)=>{const body=JSON.parse(opt.body);calls.push([url,body]);const r=await responder(url,body);return r instanceof Response?r:Response.json(r);}}};}
test("default disabled and exact canonical list/empty detail",async()=>{const f=fixture((url)=>url.endsWith("list_v2")?{state:"ready",version:2,rows:[{...meta,state:"active",revision:2}],next_after:null}:{state:"empty",version:3,revision:2,chat:meta});await assert.rejects(createSharedHistoryClient(f.args,{...f.options,enabled:false}));assert.equal(f.calls.length,0);const c=await createSharedHistoryClient(f.args,f.options);assert.equal((await c.listAll())[0].id,id);assert.deepEqual((await c.read(id,2)).messages,[]);assert.equal(f.calls[0][1].p_expected,owner);});
test("legacy envelope validation retained and foreign detail rejected",async()=>{const envelope={state:"ready",version:2,readOnly:true,chat:meta,messages:[{id:mid,chat_id:id,role:"user",content:"fixture",created_at:t,attachments:[],research_job_id:null,citations:[]}]};const f=fixture(()=>({state:"ready",version:3,revision:2,envelope}));const c=await createSharedHistoryClient(f.args,f.options);assert.equal((await c.read(id,2)).messages[0].content,"fixture");envelope.messages[0].chat_id=mid;await assert.rejects(c.read(id,2),/invalid_response/);});
test("prepare exact immutable model/length; Edge takes IDs only; unknown not retried",async()=>{const f=fixture((url)=>url.endsWith("prepare_v2")?{state:"prepared",revision:3}:url.endsWith("/genapi")?new Response(null,{status:504}):{state:"unknown",revision:3});const c=await createSharedHistoryClient(f.args,f.options);const x=await c.send(id,2,"fixture-model","prompt","short");assert.equal(x.state,"unknown");assert.equal(x.preparedConfirmed,true);assert.equal(f.calls[0][1].p_response_length,"short");assert.deepEqual(f.calls[1][1],{action:"shared-chat-turn",chatId:id,requestId:rq});assert.equal(f.calls.filter(([url])=>url.endsWith("/genapi")).length,1);});
test("lost prepare response does not trigger provider without exact status confirmation",async()=>{const f=fixture((url)=>url.endsWith("prepare_v2")?new Response(null,{status:504}):{state:"not_found"});const c=await createSharedHistoryClient(f.args,f.options);assert.equal((await c.send(id,2,"fixture","text")).state,"not_found");assert.equal(f.calls.some(([url])=>url.endsWith("/genapi")),false);});
test("account change after network rejects response; delete is ticket-bound",async()=>{let f;f=fixture(()=>{f.setSession(sess("22222222-2222-4222-8222-222222222222"));return {state:"ready",version:2,rows:[],next_after:null};});const c=await createSharedHistoryClient(f.args,f.options);await assert.rejects(c.listAll(),/account_changed/);const g=fixture((url)=>url.endsWith("delete_prepare_v2")?{state:"deleting",revision:3,ticket:rq}:{state:"deleted",revision:4});const d=await createSharedHistoryClient(g.args,g.options);assert.equal((await d.remove(id,2,false)).state,"consent_required");assert.equal(g.calls.length,0);assert.equal((await d.remove(id,2,true)).state,"deleted");assert.deepEqual(g.calls[1][1],{action:"shared-delete-run",ticket:rq});});

test("canonical workspace exact RPCs are authenticated, revision zero allowed and no direct table fallback",async()=>{
 const f=fixture(()=>({state:"ready",revision:0}));const c=await createSharedHistoryClient(f.args,f.options);
 await c.workspaceCapability();await c.workspaceRead();await c.workspaceApply(0,rq,{action:"project_patch",id,patch:{notes:"fixture"}});await c.workspaceReceipt(rq);
 assert.deepEqual(f.calls.map(x=>x[0].split("/").at(-1)),["ai_shared_workspace_capability_v2","ai_shared_workspace_read_v2","ai_shared_workspace_apply_v2","ai_shared_workspace_receipt_v2"]);
 assert.deepEqual(f.calls[2][1],{p_expected:owner,p_revision:0,p_mutation:rq,p_op:{action:"project_patch",id,patch:{notes:"fixture"}}});assert.equal(f.calls[3][1].p_mutation,rq);
});
test("canonical project send binds stable ID/revision and never sends client snapshot; stale stops dispatch",async()=>{
 const p={id:mid,revision:0,name:"private local preview",snapshot:"MUST NOT SEND"};
 const f=fixture((url)=>url.endsWith("capability_v3")?{version:3,enabled:true}:url.endsWith("prepare_v3")?{state:"workspace_conflict",workspaceRevision:1}:assert.fail("unexpected dispatch"));
 const c=await createSharedHistoryClient(f.args,f.options);
 await assert.rejects(c.sendProject(id,2,"chatgpt","typed",p),/consent_required/);assert.equal(f.calls.length,0);
 const x=await c.sendProject(id,2,"chatgpt","typed",p,{confirmed:true});assert.equal(x.state,"workspace_conflict");
 assert.deepEqual(f.calls[1][1],{p_expected:owner,p_chat:id,p_request:rq,p_message:mid,p_revision:2,p_model:"chatgpt",p_text:"typed",p_project:mid,p_workspace_revision:0,p_confirmed:true,p_mode:null,p_batch:null,p_response_length:"long"});
 assert.equal(f.calls.length,2);
});
test("canonical project research sends only typed prompt to private prepare; search gets IDs",async()=>{
 const p={id:mid,revision:5};
 const f=fixture(url=>url.endsWith("capability_v3")?{version:3,enabled:true}:url.endsWith("prepare_v3")?{state:"research_pending",revision:3}:url.endsWith("/research")?{state:"queued",researchId:id}:assert.fail("unexpected route"));
 const c=await createSharedHistoryClient(f.args,f.options),r=await c.sendProject(id,2,"chatgpt","typed",p,{confirmed:true,researchMode:"web"});
 assert.equal(r.preparedConfirmed,true);assert.equal(f.calls[1][1].p_mode,"web");assert.equal(f.calls[1][1].p_text,"typed");assert.deepEqual(f.calls[2][1],{action:"shared-start",chatId:id,requestId:rq});
});
test("canonical project cards require server receipt and exact frozen message; unverified raw markers stay plain",async()=>{
 const snapshot={version:3,workspaceRevision:0,project:{id,name:"<script>private</script>",description:"d",notes:"n",instructions:"i",archived:false,state:"idea"},tasks:[{id:rq,title:"task",description:"",tag:"",done:false,priority:2,deadline:"2027-01-03"}]},
 card={messageId:mid,projectId:id,workspaceRevision:0,text:"typed",snapshot},msg={id:mid,role:"user",content:"typed\n\n[AI_STUDIO_PROJECT_V1]\n"+JSON.stringify(snapshot)};
 let cards=[];const f=fixture(url=>url.endsWith("capability_v3")?{version:3,enabled:true}:{state:"ready",cards});const c=await createSharedHistoryClient(f.args,f.options);
 assert.equal((await c.projectCards(id,[msg])).size,0);cards=[card];assert.deepEqual((await c.projectCards(id,[msg])).get(mid),card);
 assert.deepEqual(f.calls.at(-1)[1],{p_expected:owner,p_chat:id,p_messages:[mid]});
 cards=[{...card,text:"different"}];await assert.rejects(c.projectCards(id,[msg]),/invalid_response/);
 cards=[{...card,projectId:rq}];await assert.rejects(c.projectCards(id,[msg]),/invalid_response/);
});
test("canonical project file reuse binds project and verified batch in one RPC; no raw snapshot",async()=>{
 const p={id:mid,revision:9},batch={state:"ready",batch:id,revision:4,items:[{item:mid,name:"a.txt",size:1,mime:"text/plain",state:"received"}]};
 const f=fixture((url)=>url.endsWith("capability_v3")?{version:3,enabled:true}:url.endsWith("upload_for_chat_v2")?batch:url.endsWith("prepare_v3")?{state:"prepared",revision:5}:url.endsWith("/genapi")?{state:"settled",revision:6}:assert.fail("unexpected"));
 const c=await createSharedHistoryClient(f.args,f.options),r=await c.sendFiles(id,3,"chatgpt","typed",[],{useExisting:true,project:p,confirmed:true});
 assert.equal(r.state,"settled");assert.equal(f.calls[2][1].p_batch,id);assert.equal(f.calls[2][1].p_project,mid);assert.equal(f.calls[2][1].p_workspace_revision,9);assert.equal(f.calls[2][1].p_text,"typed");assert.equal(Object.hasOwn(f.calls[2][1],"p_project_snapshot"),false);
});
