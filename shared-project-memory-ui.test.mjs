import test from "node:test";import assert from "node:assert/strict";import {createProjectMemoryPanel} from "./shared-project-memory-ui.mjs";import {readFile} from "node:fs/promises";
class Node{constructor(doc,tag){this.ownerDocument=doc;this.tagName=tag;this.children=[];this.handlers={};this.textContent="";this.disabled=false;}append(...xs){this.children.push(...xs);}replaceChildren(...xs){this.children=xs;}setAttribute(){}addEventListener(e,cb){this.handlers[e]=cb;}click(){if(!this.disabled)return this.handlers.click?.();}change(v){this.value=v;return this.handlers.input?.();}}
const doc={createElement(tag){return new Node(doc,tag);}},find=(n,p)=>p(n)?n:n.children.map(x=>find(x,p)).find(Boolean),label=(n,s)=>find(n,x=>x.tagName==="button"&&x.textContent===s);
const row={id:"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02",title:"<script>private</script>",content:"<img src=x>",pinned:false};
test("actual panel renders text-only, edits and pins, explicit delete, refreshes shared revision",async()=>{
 const root=new Node(doc,"root"),ops=[],revs=[];let v={state:"ready",view:{revision:1,memories:[row]},pending:false};
 const panel=createProjectMemoryPanel({root,client:{load:async()=>v,mutate:async(rv,op)=>{ops.push([rv,op]);v={state:"saved",view:{revision:rv+1,memories:op.action==="delete"?[]:[{...row,...op.patch}]},pending:false};return v;}},onRevision:async n=>revs.push(n),confirmAction:()=>true});
 await panel.refresh();assert.ok(find(root,n=>n.tagName==="strong"&&n.textContent===row.title));assert.ok(find(root,n=>n.tagName==="p"&&n.textContent===row.content));await label(root,"Закрепить").click();assert.deepEqual(ops[0],[1,{action:"patch",id:row.id,patch:{pinned:true}}]);label(root,"Изменить").click();const field=find(root,n=>n.tagName==="textarea");field.change("new draft");await label(root,"Сохранить").click();assert.equal(ops[1][1].patch.content,"new draft");await label(root,"Удалить").click();assert.equal(ops[2][1].confirmed,true);assert.deepEqual(revs,[1,2,3,4]);
});
test("unknown receipt blocks mutations and stale draft needs explicit rebase",async()=>{
 const root=new Node(doc,"root");let n=0,v={state:"ready",view:{revision:1,memories:[row]},pending:false};
 const panel=createProjectMemoryPanel({root,client:{load:async()=>v,mutate:async()=>{n++;return v={state:"conflict",view:{revision:2,memories:[row]},pending:false};}},confirmAction:()=>false});
 await panel.refresh();label(root,"Изменить").click();await label(root,"Сохранить").click();assert.equal(n,1);assert.equal(label(root,"Сохранить").disabled,true);label(root,"Подтвердить новую версию").click();assert.equal(label(root,"Сохранить").disabled,true);
});
test("normal app attaches the actual memory panel",async()=>{const s=await readFile(new URL("./app.js",import.meta.url),"utf8");assert.match(s,/add\("Память проекта"/);assert.match(s,/createProjectMemoryPanel/);assert.match(s,/workspaceView\?\.revision!==revision\)await loadProjectsAndTasks/);});
