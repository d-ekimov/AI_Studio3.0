import assert from "node:assert/strict";
const sleep=ms=>new Promise(r=>setTimeout(r,ms));const wait=async fn=>{for(let i=0;i<100;i++){try{const x=await fn();if(x)return x;}catch{}await sleep(100);}throw Error("Browser timeout");};
let ws;
try{
const target=await wait(async()=>{const r=await fetch("http://127.0.0.1:9223/json/list").then(x=>x.json());return r.find(x=>x.type==="page"&&x.webSocketDebuggerUrl);});ws=new WebSocket(target.webSocketDebuggerUrl);await new Promise((ok,no)=>{ws.addEventListener("open",ok,{once:true});ws.addEventListener("error",no,{once:true});});
let n=0;const pending=new Map();const call=(method,params={})=>new Promise((ok,no)=>{const id=++n;pending.set(id,r=>r.error?no(Error(r.error.message)):ok(r.result));ws.send(JSON.stringify({id,method,params}));});
ws.addEventListener("message",({data})=>{const r=JSON.parse(data);if(r.id&&pending.has(r.id)){pending.get(r.id)(r);pending.delete(r.id);}if(r.method==="Page.javascriptDialogOpening")void call("Page.handleJavaScriptDialog",{accept:true});});
await call("Network.enable");await call("Network.setBlockedURLs",{urls:["https://*","http://*supabase.co*"]});await call("Page.enable");
const page="http://127.0.0.1:4173/__mock__/index.html";
const evaluate=async(expression)=>{const r=await call("Runtime.evaluate",{expression,returnByValue:true,awaitPromise:true});if(r.exceptionDetails)throw Error(r.exceptionDetails.exception?.description||r.exceptionDetails.text);return r.result.value;};
await call("Page.navigate",{url:page});
await wait(()=>evaluate("window.__workspaceFixture?.tableCalls.includes('ai_chats')"));assert.equal(await evaluate("window.__workspaceFixture.rpcCalls.length"),0);assert(await evaluate("window.__workspaceFixture.tableCalls.includes('ai_projects')&&window.__workspaceFixture.tableCalls.includes('ai_tasks')"));console.log("WORKSPACE_ONLY_DEFAULT_OFF_LEGACY_ENTRYPOINT_PASS");
await call("Network.setCookie",{name:"workspace-fixture",value:"enabled",url:page});await call("Page.navigate",{url:page});
await wait(()=>evaluate("document.querySelector('#workspaceProjectsStatus')?.textContent.includes('версия 0')&&window.__workspaceFixture?.tableCalls.includes('ai_chats')"));
const result=await evaluate("("+ (async function(){
const q=s=>document.querySelector(s),f=window.__workspaceFixture,until=async fn=>{for(let i=0;i<120;i++){if(fn())return;await new Promise(r=>setTimeout(r,50));}throw Error("UI state timeout "+JSON.stringify({rpc:f.rpcCalls.map(x=>[x.name,x.arg.p_op?.action,x.arg.p_op?.patch]),tasks:f.payload.tasks,taskStatus:q("#workspaceTasksStatus")?.textContent,taskList:q("#taskList")?.textContent,taskCheck:q(".task-check")?.disabled,toast:q("#toast")?.textContent}));};
const clickText=(root,text)=>[...q(root).querySelectorAll("button")].find(b=>b.textContent===text).click();
const fill=(id,val)=>{q(id).value=val;};
const save=()=>q("#dialogConfirm").click();
q('[data-page="projects"]').click();await until(()=>!q("#addProject").disabled);q("#addProject").click();fill("#workspaceName","Project fixture");fill("#workspaceDescription","No real data");save();await until(()=>f.payload.projects.length===1&&!q("#appDialog").open);
const p=f.payload.projects[0].id;
clickText("#projectGrid","Добавить задачу");fill("#workspaceTaskTitle","Task fixture");save();await until(()=>f.payload.tasks.length===1&&!q("#appDialog").open);
if(f.payload.tasks[0].projectId!==p)throw Error("project binding");
q('[data-page="tasks"]').click();await until(()=>q(".task-check")&&!q(".task-check").disabled);q(".task-check").checked=true;q(".task-check").dispatchEvent(new Event("change",{bubbles:true}));await until(()=>f.payload.tasks[0].done===true&&!q(".task-check").disabled);
clickText("#taskList","Изменить");fill("#workspaceTaskProject","");fill("#workspaceTaskTitle","Moved task");save();await until(()=>f.payload.tasks[0].projectId===null&&!q("#appDialog").open);
clickText("#taskList","Удалить");await until(()=>f.payload.tasks.length===0);
q('[data-page="projects"]').click();await until(()=>!q("#addProject").disabled);clickText("#projectGrid","Удалить");await until(()=>f.payload.projects.length===0);
if(f.tableCalls.some(t=>["ai_projects","ai_tasks"].includes(t)))throw Error("legacy workspace writer/read used");
if(!f.tableCalls.includes("ai_chats"))throw Error("legacy chat not loaded");
if(window.__textCatalogFixture.observed.length)throw Error("paid route used");
f.disable();clickText("#workspaceProjectsStatus","Обновить");await until(()=>q("#workspaceProjectsStatus").textContent.includes("ещё не включено"));if(!q("#addProject").disabled)throw Error("disabled cap allows mutation");f.enable();clickText("#workspaceProjectsStatus","Обновить");await until(()=>!q("#addProject").disabled);
f.changeOwner();await until(()=>q("#addProject").disabled&&q("#projectGrid").textContent.indexOf("Project fixture")===-1);const before=f.rpcCalls.length;q("#addProject").click();await new Promise(r=>setTimeout(r,150));if(f.rpcCalls.length!==before)throw Error("account rollover crossed");
return {rpcCalls:before,operations:f.rpcCalls.filter(x=>x.name.endsWith("apply_v2")).map(x=>x.arg.p_op.action),legacyChat:true,ownerCleared:true,serverDisabled:true};}).toString()+")()");
assert.deepEqual(result.operations,["project_create","task_create","task_patch","task_patch","task_delete","project_delete"]);console.log("WORKSPACE_ONLY_REAL_BROWSER_PROJECT_TASK_CAS_RECEIPT_OWNER_PASS",JSON.stringify(result));
}finally{ws?.close();}
