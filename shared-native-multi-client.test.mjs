import test from "node:test";import assert from "node:assert/strict";import {readFile} from "node:fs/promises";
import {createNativeMultiClient,multiParticipants} from "./shared-native-multi-client.mjs";
const chat="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",branch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01",round="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02";
const parts=multiParticipants(["chatgpt","deepseek"]);
const state=(index,status="ready")=>({id:round,chatId:chat,branchId:branch,status,currentIndex:index,replies:[],participants:parts});
test("native exact stable participant IDs, independent flag and expected step indices",async()=>{const calls=[];const client=createNativeMultiClient(async b=>{calls.push(b);if(b.action==="multi-create")return {...state(0),discussionMode:"independent"};if(b.action==="multi-advance")return {...(b.expectedIndex===0?state(1):state(2,"completed")),discussionMode:"independent"};throw Error();});const r=await client.start({chatId:chat,branchId:branch,roundId:round,prompt:"fixture",participants:parts,sequential:false});assert.equal(calls[0].discussionMode,"independent");assert.equal(calls[0].participants[0].modelId,"gpt-6-sol");assert.equal((await client.run(r)).status,"completed");assert.deepEqual(calls.slice(1).map(x=>x.expectedIndex),[0,1]);});
test("lost round advance checks status once, does not repeat paid step",async()=>{const calls=[];const c=createNativeMultiClient(async b=>{calls.push(b.action);if(b.action==="multi-advance")throw Error("lost");return state(0,"claimed");});const r=await c.run(state(0));assert.equal(r.interrupted,true);assert.deepEqual(calls,["multi-advance","multi-status"]);});
test("legacy-only bridge row may have no round and exact history cursor",async()=>{const p=createNativeMultiClient(async b=> b.action==="multi-list"?{chats:[{chat_id:chat,branch_id:branch,participants:parts,round_id:null}],nextCursor:null}:{messages:[{id:round,sequence_no:1,role:"assistant",participant_id:parts[1].modelId,content:"exact"},{id:branch,sequence_no:0,role:"user",participant_id:null,content:"first"}],nextBefore:null});assert.equal((await p.listAll())[0].round_id,null);assert.deepEqual((await p.restoreAll(chat,branch)).map(x=>x.content),["first","exact"]);});
test("retry/reconcile requires explicit confirmation, delete exact ids",async()=>{const calls=[];const c=createNativeMultiClient(async b=>{calls.push(b);return b.action==="multi-delete"?{ok:true}:state(0);});await assert.rejects(c.control(state(0,"stopped"),"retry"));await c.control(state(0,"settlement_unknown"),"reconcile",true);await c.remove([chat],true);assert.equal(calls[0].decision,"skip_unknown");assert.deepEqual(calls[1].chatIds,[chat]);});

const owner="11111111-1111-4111-8111-111111111111",batch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03",request="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04",ticket="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa05",path=owner+"/multi/"+chat+"/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa06.txt";
const fd={name:"fixture.txt",mime:"text/plain",size:5,path},blob={name:"fixture.txt",mime:"text/plain",ext:"txt",size:5,blob:new Blob(["hello"])};
const readyBatch={state:"ready",batch,chatId:chat,branchId:branch,roundId:round,modelIds:parts.map(x=>x.modelId),items:[{item:request,name:fd.name,mime:fd.mime,size:fd.size,state:"received"}]};
const cap={enabled:true,mode:"owner_direct",controlsVersion:1,richHistoryVersion:1,nativeCleanupVersion:1,richAttachments:true};
test("rich native creation uses verified batch, stable model scope, and exact rich restore",async()=>{
 const calls=[],trans=[];
 const transport={nativeUploadForBranch:async()=>({state:"not_found"}),nativeUploadPrepare:async(...a)=>{trans.push(a);return {...readyBatch,state:"prepared"};},nativeUploadReady:async(...a)=>{trans.push(a);return readyBatch;}};
 const client=createNativeMultiClient(async b=>{calls.push(b);if(b.action==="multi-capabilities")return cap;if(b.action==="multi-create-with-attachments")return {...state(0),attachments:[fd]};if(b.action==="multi-restore-rich")return {messages:[{id:request,sequence_no:0,role:"user",content:"fixture",attachments:[fd]}],nextBefore:null};throw Error(b.action);},{owner,transport});
 await client.capabilities();const r=await client.startWithFiles({chatId:chat,branchId:branch,roundId:round,requestId:request,prompt:"file question",participants:parts,files:[blob]});
 assert.equal(r.preparedConfirmed,true);assert.equal(calls[1].attachmentBatch,batch);assert.equal(calls[1].roundId,round);assert.equal(calls[1].attachments,undefined);assert.equal(calls[1].files,undefined);assert.deepEqual(trans[0].slice(0,4),[chat,branch,round,request]);assert.deepEqual(trans[0].at(-1),parts.map(p=>p.modelId));assert.equal(trans[1][0],batch);
 assert.deepEqual((await client.restoreAll(chat,branch))[0].attachments,[fd]);assert.equal(calls.at(-1).richHistoryVersion,1);
});
test("unsupported model cannot upload; existing ready batch requires confirmed reuse, lost create only checks exact status",async()=>{
 const calls=[];let uploadCalls=0;const transport={nativeUploadForBranch:async()=>{uploadCalls++;return readyBatch;},nativeUploadPrepare:async()=>{throw Error("new upload prohibited");},nativeUploadReady:async()=>{throw Error("repeat upload prohibited");}};
 const client=createNativeMultiClient(async b=>{calls.push(b);if(b.action==="multi-capabilities")return cap;if(b.action==="multi-create-with-attachments")throw Error("lost");if(b.action==="multi-status")return {...state(0),attachments:[fd]};throw Error();},{owner,transport});
 await client.capabilities();
 await assert.rejects(client.startWithFiles({chatId:chat,branchId:branch,roundId:round,participants:[...parts.slice(0,1),{modelId:"grok-4-6"}],prompt:"prompt",files:[blob]}),/поддерживаемые/);
 assert.equal(uploadCalls,0);
 const blocked=await client.startWithFiles({chatId:chat,branchId:branch,roundId:request,participants:parts,prompt:"fixture",files:[]});assert.equal(blocked.uploadPending,true);assert.equal(calls.length,1);
 const r=await client.startWithFiles({chatId:chat,branchId:branch,roundId:request,participants:parts,prompt:"fixture",files:[],useExisting:true});
 assert.equal(r.interrupted,true);assert.equal(r.preparedConfirmed,true);assert.deepEqual(calls.slice(1).map(x=>x.action),["multi-create-with-attachments","multi-status"]);assert.equal(calls[1].roundId,round);assert.equal(calls[2].roundId,round);
});
test("rich restore rejects foreign paths and never substitutes legacy response",async()=>{
 const calls=[];const c=createNativeMultiClient(async b=>{calls.push(b.action);if(b.action==="multi-capabilities")return cap;return {messages:[{id:request,sequence_no:0,role:"user",content:"fixture",attachments:[{...fd,path:path.replace(owner,"22222222-2222-4222-8222-222222222222")}]}],nextBefore:null};},{owner});await c.capabilities();await assert.rejects(c.restoreAll(chat,branch));assert.deepEqual(calls,["multi-capabilities","multi-restore-rich"]);
});
test("rich cleanup explicitly confirms and resumes same ticket, never calls plain delete",async()=>{
 const calls=[],transport={nativeCleanupForChat:async()=>({state:"deleting",kind:"chat",batch:null,ticket}),nativeCleanupPrepare:async()=>{throw Error("new ticket");},nativeCleanupRun:async t=>{calls.push(t);return {state:calls.length===1?"deleting":"deleted"};}};
 const c=createNativeMultiClient(async b=>{if(b.action==="multi-capabilities")return cap;throw Error("plain delete not allowed");},{owner,transport});
 await c.capabilities();await assert.rejects(c.remove([chat],false));await c.remove([chat],true);assert.deepEqual(calls,[ticket,ticket]);
});
test("catalog preserves every actually available stable model, disables unavailable and rejects duplicate aliases",async()=>{
 const c=createNativeMultiClient(async b=>{assert.equal(b.action,"catalog");return {catalogVersion:1,models:[{id:"gpt-6-sol",name:"GPT",available:true},{id:"gemini-2-5-flash-lite",name:"Gemini Lite",available:true},{id:"grok-4-6",name:"Grok",available:true},{id:"grok-3",name:"Retired",available:false}]};});await c.models();
 assert.deepEqual(c.participants(["chatgpt","gemini-2-5-flash-lite","grok-4-6"]).map(x=>x.modelId),["gpt-6-sol","gemini-2-5-flash-lite","grok-4-6"]);assert.throws(()=>c.participants(["chatgpt","gpt-6-sol"]));assert.throws(()=>c.participants(["chatgpt","grok-3"]));
});
test("ordinary shared web Multi route uses prepared private files and rich display, no legacy upload fallback",async()=>{
 const source=await readFile(new URL("./app.js",import.meta.url),"utf8");const a=source.slice(source.indexOf("async function sendSharedMulti("),source.indexOf("// Generate one reply per participant"));
 assert.match(a,/multiFiles.preparedFiles\(\)/);assert.match(a,/client.startWithFiles/);assert.doesNotMatch(a,/multiFiles.upload\(/);assert.match(source,/m.attachments\|\|\[\],m\)/);assert.match(source,/renderNativePending/);assert.match(source,/nativePreviousToggle/);assert.match(source,/renderNativeCatalog/);
});

const job="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa08",source="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa09";
const researchCap={...cap,researchHistoryVersion:1,nativeResearch:true,researchModels:parts.map(x=>x.modelId)};
const sourceCitation={source_id:source,label:"S1",url:"https://fixture.invalid/article",title:"Fixture",quote:"synthetic verified source"};
const researchState=(index,status="ready",researchStatus="queued",replies=[])=>({...state(index,status),researchMode:"web",researchId:job,researchStatus,replies});
test("native research explicit consent, one search job, bounded poll before participant replies",async()=>{
 const calls=[],worker=[];let polls=0;
 const c=createNativeMultiClient(async b=>{calls.push(b);if(b.action==="multi-capabilities")return researchCap;if(b.action==="multi-create-research")return researchState(0);if(b.action==="multi-status")return researchState(0,"ready",++polls===1?"running":"ready");if(b.action==="multi-advance")return researchState(b.expectedIndex+1,b.expectedIndex===1?"completed":"ready","ready",parts.slice(0,b.expectedIndex+1).map(p=>({modelId:p.modelId,text:"verified",researchId:job,citations:[sourceCitation]})));throw Error(b.action);},{owner,delay:async()=>{},transport:{nativeResearchStep:async(...a)=>worker.push(a)}});
 await c.capabilities();await assert.rejects(c.startResearch({chatId:chat,branchId:branch,roundId:round,prompt:"question",participants:parts,mode:"web",confirmed:false}));assert.equal(calls.length,1);
 const r=await c.startResearch({chatId:chat,branchId:branch,roundId:round,prompt:"question",participants:parts,mode:"web",confirmed:true});
 assert.equal(calls[1].query,"question");assert.equal(calls[1].attachmentBatch,undefined);assert.equal(calls[1].researchHistoryVersion,1);
 const result=await c.run(r);assert.equal(result.status,"completed");assert.deepEqual(worker,[[round,job]]);assert.deepEqual(calls.map(x=>x.action),["multi-capabilities","multi-create-research","multi-status","multi-status","multi-advance","multi-advance"]);
});
test("research history v3 retains exact sources and denies invalid source URL without fallback",async()=>{
 let malformed=false;const calls=[];const c=createNativeMultiClient(async b=>{calls.push(b.action);if(b.action==="multi-capabilities")return {...researchCap,nativeResearch:false};return {messages:[{id:request,sequence_no:1,role:"assistant",content:"evidence",attachments:[],research_job_id:job,citations:[{...sourceCitation,url:malformed?"javascript:alert(1)":sourceCitation.url}]}],nextBefore:null};},{owner});await c.capabilities();
 assert.deepEqual((await c.restoreAll(chat,branch))[0].citations,[sourceCitation]);malformed=true;await assert.rejects(c.restoreAll(chat,branch));
 assert.deepEqual(calls,["multi-capabilities","multi-restore-research","multi-restore-research"]);
});
test("research with exact upload batch confirms once and lost create never restarts it",async()=>{
 const calls=[];const t={nativeResearchStep:async()=>{},nativeUploadForBranch:async()=>readyBatch,nativeUploadPrepare:async()=>{throw Error("unexpected upload");}};
 const c=createNativeMultiClient(async b=>{calls.push(b);if(b.action==="multi-capabilities")return researchCap;if(b.action==="multi-create-research")throw Error("lost");if(b.action==="multi-status")return {...researchState(0),attachments:[fd]};throw Error(b.action);},{owner,transport:t});
 await c.capabilities();const args={chatId:chat,branchId:branch,roundId:round,prompt:"typed query",participants:parts,mode:"web",confirmed:true,withFiles:true,files:[]};
 const blocked=await c.startResearch(args);assert.equal(blocked.uploadPending,true);
 const recovered=await c.startResearch({...args,useExisting:true});assert.equal(recovered.preparedConfirmed,true);assert.equal(recovered.interrupted,true);assert.equal(calls[1].attachmentBatch,batch);assert.equal(calls[1].query,"typed query");assert.deepEqual(calls.map(x=>x.action),["multi-capabilities","multi-create-research","multi-status"]);
});
test("native research stop is explicit and cancellation never calls generic provider",async()=>{
 const calls=[],c=createNativeMultiClient(async b=>{calls.push(b);if(b.action==="multi-capabilities")return researchCap;return {...researchState(0,"stopped","running"),researchCancelRequested:true,researchCancelState:"cancellation_pending"};},{owner});await c.capabilities();
 await assert.rejects(c.cancelResearch(researchState(0),false));assert.equal(calls.length,1);
 const result=await c.cancelResearch(researchState(0),true);assert.equal(result.researchCancelState,"cancellation_pending");assert.equal(calls[1].action,"multi-research-cancel");
});

test("normal web composer confirms one shared search before uploads and uses native research routes, no generic provider fallback",async()=>{
 const source=await readFile(new URL("./app.js",import.meta.url),"utf8"),a=source.slice(source.indexOf("async function sendSharedMulti("),source.indexOf("// Generate one reply per participant"));
 assert.ok(a.indexOf("Запустить одно общее интернет-исследование")<a.indexOf("multiFiles.preparedFiles()"));assert.match(a,/client.startResearch\(/);assert.doesNotMatch(a,/multiResearch.prepare\(|genapi.chat\(/);assert.match(source,/client.cancelResearch\(round,true\)/);assert.match(source,/m.attachments\|\|\[\],m\)/);
 const t=await readFile(new URL("./shared-history-client.mjs",import.meta.url),"utf8");assert.match(t,/action:"native-step",researchHistoryVersion:1,roundId:round,id:job/);assert.match(t,/"multi-restore-research"/);
});

test("compare refuses a round that did not durably confirm independent mode; no advance",async()=>{
 const calls=[];const c=createNativeMultiClient(async b=>{calls.push(b.action);return state(0);});const r=await c.start({chatId:chat,branchId:branch,roundId:round,prompt:"same question",participants:parts,sequential:false});assert.equal(r.status,"receipt_unconfirmed");assert.equal((await c.run(r)).status,"receipt_unconfirmed");assert.deepEqual(calls,["multi-create","multi-status"]);
});
test("normal web compare with research/files creates one independent server round and no generic upload fallback",async()=>{
 const s=await readFile(new URL("./app.js",import.meta.url),"utf8");const a=s.slice(s.indexOf("async function startNativeComparison"),s.indexOf('$("#compareRun").addEventListener'));
 assert.match(a,/sequential:false,sharePreviousRounds:false/);assert.match(a,/client.startResearch/);assert.match(a,/client.startWithFiles/);assert.match(a,/r.discussionMode!=="independent"/);assert.doesNotMatch(a,/compareFiles.upload\(|genapi.chat\(/);assert.match(s,/compareNativeCurrent/);
});
const projectCap={...researchCap,projectHistoryVersion:1,nativeProject:true},projectId="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01";
const projectSnapshot={version:3,workspaceRevision:2,project:{id:projectId,name:"Private project",description:"private description",notes:"frozen",instructions:"private",archived:false,state:"idea"},tasks:[]};
test("native canonical project start binds exact project ID/revision and requires explicit consent",async()=>{
 const calls=[];let stale=false;
 const c=createNativeMultiClient(async b=>{calls.push(b);if(b.action==="multi-capabilities")return projectCap;if(b.action==="multi-create-project"){if(stale)throw Object.assign(Error("conflict"),{code:"workspace_conflict"});return {...state(0),projectContext:projectSnapshot};}throw Error("unexpected "+b.action);},{owner});
 await c.capabilities();const args={chatId:chat,branchId:branch,roundId:round,prompt:"typed",participants:parts,project:{id:projectId,revision:2,name:"client private",snapshot:"FORGED"},projectConfirmed:true};
 await assert.rejects(c.startProject({...args,projectConfirmed:false}),/Подтвердите/);assert.equal(calls.length,1);
 const r=await c.startProject(args);assert.equal(r.preparedConfirmed,true);assert.equal(calls[1].projectId,projectId);assert.equal(calls[1].workspaceRevision,2);assert.equal(calls[1].prompt,"typed");assert.equal(calls[1].projectHistoryVersion,1);assert.ok(!JSON.stringify(calls[1]).includes("FORGED"));assert.ok(!JSON.stringify(calls[1]).includes("client private"));
 stale=true;await assert.rejects(c.startProject(args),/Проект изменился/);assert.equal(calls.length,3);
});
test("native project history uses new version and rejects unverified assistant snapshot",async()=>{
 let role="user";const calls=[];const c=createNativeMultiClient(async b=>{calls.push(b);if(b.action==="multi-capabilities")return projectCap;return {messages:[{id:request,sequence_no:0,role,content:"typed",attachments:[],research_job_id:null,citations:[],project_context:projectSnapshot}],nextBefore:null};},{owner});
 await c.capabilities();assert.deepEqual((await c.restoreAll(chat,branch))[0].project_context,projectSnapshot);assert.equal(calls[1].action,"multi-restore-project");assert.equal(calls[1].projectHistoryVersion,1);
 role="assistant";await assert.rejects(c.restoreAll(chat,branch),/История проекта/);
});
test("native project plus file and research uses one exact batch and typed prompt without project bytes",async()=>{
 const calls=[],t={nativeResearchStep:async()=>{},nativeUploadForBranch:async()=>({state:"ready",batch,chatId:chat,branchId:branch,roundId:round,modelIds:parts.map(x=>x.modelId),items:[]})};
 const c=createNativeMultiClient(async b=>{calls.push(b);if(b.action==="multi-capabilities")return projectCap;if(b.action==="multi-create-project")return {...researchState(0),projectContext:projectSnapshot,attachments:[fd]};throw Error(b.action);},{owner,transport:t});
 await c.capabilities();const x=await c.startProject({chatId:chat,branchId:branch,roundId:round,prompt:"typed query",participants:parts,project:{id:projectId,revision:2},projectConfirmed:true,mode:"web",withFiles:true,useExisting:true});
 assert.equal(x.preparedConfirmed,true);assert.equal(calls[1].attachmentBatch,batch);assert.equal(calls[1].prompt,"typed query");assert.equal(calls[1].mode,"web");assert.equal(calls[1].projectId,projectId);assert.equal(Object.hasOwn(calls[1],"projectContext"),false);assert.equal(calls.length,2);
});
