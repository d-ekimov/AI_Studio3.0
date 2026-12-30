import test from "node:test";import assert from "node:assert/strict";import {readFile} from "node:fs/promises";
import {createCanonicalWorkspaceClient,checkWorkspacePayload} from "./shared-workspace-client.mjs";
const owner="11111111-1111-4111-8111-111111111111",pid="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01",tid="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02",mid="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03",time="2026-12-29T12:00:00Z";
const base={projects:[{id:pid,name:"Web project",description:"desc",notes:"private note",instructions:"private instruction",archived:false,state:"idea",icon:"✧",color:"blue-bg",createdAt:time,updatedAt:time}],tasks:[{id:tid,projectId:pid,title:"Task",description:"desc",tag:"New",done:false,priority:3,deadline:"2027-01-03",createdAt:time,updatedAt:time}]};
function storage(){const map=new Map();return {getItem:k=>map.get(k)??null,setItem:(k,v)=>map.set(k,v),removeItem:k=>map.delete(k),map};}
function fx(behavior="success"){let revision=0,payload=structuredClone(base),receipt=null;const calls=[];return {calls,storage:storage(),setRevision:n=>revision=n,transport:{workspaceCapability:async()=>({version:2,enabled:true,sealed:true}),workspaceRead:async()=>({state:"ready",version:2,revision,payload}),workspaceApply:async(r,m,op)=>{calls.push(["apply",r,m,op]);if(behavior==="unknown")throw Error("lost");if(behavior==="conflict"){revision++;return {state:"conflict",revision};}payload.projects[0].notes=op.patch.notes;revision++;receipt={state:"replayed",mutationId:m,appliedRevision:revision,revision,payload};if(behavior==="lost")throw Error("lost");return {...receipt,state:"saved"};},workspaceReceipt:async m=>{calls.push(["receipt",m]);return receipt??{state:"not_found",mutationId:m,revision};}}};}
test("canonical view preserves original stable IDs, rich fields and zero revision; confirmed exact mutation",async()=>{
 const f=fx(),c=createCanonicalWorkspaceClient(f.transport,{owner,storage:f.storage,newId:()=>mid});assert.equal((await c.load()).view.revision,0);
 const op={action:"project_patch",id:pid,patch:{notes:"new note"}};const r=await c.mutate(0,op);assert.equal(r.state,"saved");assert.equal(r.view.payload.projects[0].notes,"new note");assert.equal(r.view.payload.tasks[0].id,tid);assert.equal(r.view.payload.projects[0].icon,"✧");assert.equal(f.storage.map.size,0);
});
test("lost response reconciles exact receipt without repeating mutation",async()=>{
 const f=fx("lost"),c=createCanonicalWorkspaceClient(f.transport,{owner,storage:f.storage,newId:()=>mid});await c.load();
 const r=await c.mutate(0,{action:"project_patch",id:pid,patch:{notes:"new private note"}});assert.equal(r.state,"replayed");assert.equal(r.view.revision,1);assert.deepEqual(f.calls.map(x=>x[0]),["apply","receipt"]);assert.equal(f.storage.map.size,0);
});
test("unconfirmed change retains only opaque marker across reload, no new writes until explicit recheck",async()=>{
 const f=fx("unknown"),c=createCanonicalWorkspaceClient(f.transport,{owner,storage:f.storage,newId:()=>mid});await c.load();
 const r=await c.mutate(0,{action:"project_patch",id:pid,patch:{notes:"secret not stored"}});assert.equal(r.state,"receipt_unconfirmed");assert.equal(r.pending,true);
 const marker=JSON.parse([...f.storage.map.values()][0]);assert.deepEqual(marker,{mutation:mid,revision:0});
 assert.equal((await c.mutate(0,{action:"project_patch",id:pid,patch:{notes:"repeat"}})).state,"unavailable");
 const next=createCanonicalWorkspaceClient(f.transport,{owner,storage:f.storage});assert.equal((await next.load()).pending,true);await assert.rejects(next.releasePending(false));assert.equal((await next.releasePending(true)).pending,false);
 assert.equal(f.calls.filter(x=>x[0]==="apply").length,1);assert.equal(f.storage.map.size,0);
});
test("stale revision never automatically overwrites; foreign or malformed payload fails closed",async()=>{
 const f=fx("conflict"),c=createCanonicalWorkspaceClient(f.transport,{owner,storage:f.storage,newId:()=>mid});await c.load();
 const r=await c.mutate(0,{action:"project_patch",id:pid,patch:{notes:"proposal"}});assert.equal(r.state,"conflict");assert.equal(r.view.revision,1);assert.equal(r.view.payload.projects[0].notes,"private note");assert.equal((await c.mutate(0,{action:"project_patch",id:pid,patch:{notes:"again"}})).state,"conflict");assert.equal(f.calls.filter(x=>x[0]==="apply").length,1);
 assert.throws(()=>checkWorkspacePayload({...base,tasks:[{...base.tasks[0],projectId:mid}]}));assert.throws(()=>checkWorkspacePayload({...base,tasks:[{...base.tasks[0],deadline:"2027-02-31"}]}));
 assert.throws(()=>checkWorkspacePayload({...base,projects:[{...base.projects[0],private_internal:"not expected"}]}));
});
test("destructive mutation requires explicit confirmation, disabled workspace can't mutate",async()=>{
 const f=fx(),c=createCanonicalWorkspaceClient(f.transport,{owner,storage:f.storage});await c.load();await assert.rejects(c.mutate(0,{action:"project_delete",id:pid,confirmed:false}),/consent_required/);assert.equal(f.calls.length,0);
 const g=createCanonicalWorkspaceClient({...f.transport,workspaceCapability:async()=>({version:2,enabled:false,sealed:false})},{owner,storage:f.storage});assert.equal((await g.load()).state,"not_enabled");assert.equal((await g.mutate(0,{action:"project_delete",id:pid,confirmed:true})).state,"unavailable");
});
test("normal web workspace reads shared only after verified client, edits rich canonical IDs and safe DOM",async()=>{
 const s=await readFile(new URL("./app.js",import.meta.url),"utf8");const a=s.slice(s.indexOf("async function loadProjectsAndTasks()"),s.indexOf("// Отрисовка проектов"));
 assert.ok(a.indexOf("if(workspaceRequested)")<a.indexOf('.from("ai_projects")'));assert.match(a,/await c.load\(\)/);
 assert.match(s,/workspaceProjectDialog\(p\)/);assert.match(s,/action:task\?"task_patch":"task_create"/);assert.match(s,/action:"project_delete"/);assert.match(s,/action:"task_reorder"/);assert.match(s,/icon.textContent=p.icon/);
 assert.doesNotMatch(s,/\$\{p\.icon\s*\|\|/);assert.match(s,/workspaceClient=createCanonicalWorkspaceClient/);
});
