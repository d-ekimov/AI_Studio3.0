import assert from 'node:assert/strict';
const ids=['gpt-6-sol','gpt-5-6-sol','gpt-5-6-luna','gpt-5-6-terra','gpt-4-1-mini','deepseek-v4-1-flash','deepseek-v3-2','deepseek-v3','gemini-3-7-flash','gemini-3-8-flash','gemini-2-5-flash-lite','grok-4-7','grok-4-6','grok-4','grok-4-3'];
const cdpPort=process.env.CDP_PORT||'9223';
const sleep=ms=>new Promise(r=>setTimeout(r,ms));const pause=async fn=>{for(let i=0;i<100;i++){try{const v=await fn();if(v)return v;}catch{}await sleep(200);}throw Error('Browser state not reached');};
let ws;
try{
 const target=await pause(async()=>{const r=await fetch('http://127.0.0.1:'+cdpPort+'/json/list').then(x=>x.json());return r.find(x=>x.type==='page'&&x.webSocketDebuggerUrl);});
 ws=new WebSocket(target.webSocketDebuggerUrl);await new Promise((resolve,reject)=>{ws.addEventListener('open',resolve,{once:true});ws.addEventListener('error',reject,{once:true});});
 let n=0;const pending=new Map();ws.addEventListener('message',({data})=>{const r=JSON.parse(data);if(r.id&&pending.has(r.id)){pending.get(r.id)(r);pending.delete(r.id);}if(r.method==='Page.javascriptDialogOpening'){console.log('NATIVE_MULTI_SYNTHETIC_CONFIRM_DIALOG');ws.send(JSON.stringify({id:++n,method:'Page.handleJavaScriptDialog',params:{accept:true}}));}if(r.method==='Runtime.consoleAPICalled'){const msg=r.params?.args?.[0]?.value;if(typeof msg==='string'&&msg.startsWith('NATIVE_FIXTURE_STAGE'))console.log(msg);}});const call=(method,params={})=>new Promise((resolve,reject)=>{const id=++n,timer=setTimeout(()=>{pending.delete(id);reject(Error('CDP timeout: '+method));},40000);pending.set(id,r=>{clearTimeout(timer);r.error?reject(Error(r.error.message)):resolve(r.result);});ws.send(JSON.stringify({id,method,params}));});
 const evaluate=async(expression)=>{const r=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(r.exceptionDetails)throw Error(JSON.stringify(r.exceptionDetails));return r.result.value;};
 await call('Page.enable');await call('Runtime.enable');
 await call('Page.addScriptToEvaluateOnNewDocument',{source:'window.confirm=()=>true;'});
 await call('Network.enable');await call('Network.setBlockedURLs',{urls:['https://*','http://*supabase.co*']});

 const base='http://127.0.0.1:4173/__mock_native__/index.html';
 const navigate=async(w,m,query='')=>{
  for(const [name,value] of [['workspace-fixture',w?'enabled':'disabled'],['multi-fixture',m?'enabled':'disabled']])
   await call('Network.setCookie',{name,value,url:base});
  await call('Page.navigate',{url:base+query});
  await pause(()=>evaluate("window.__workspaceFixture?.tableCalls.includes('ai_chats')&&!!window.__nativeMultiFixture"));
 };
 const state=()=>evaluate("({workspace:!!document.querySelector('#workspaceProjectsStatus'),multi:!!document.querySelector('#nativeMulti041Pilot'),workspaceCalls:window.__workspaceFixture.rpcCalls.length,nativeCalls:window.__nativeMultiFixture.calls.length,advances:window.__nativeMultiFixture.advances.length,legacyChat:window.__workspaceFixture.tableCalls.includes('ai_chats'),legacyWorkspace:window.__workspaceFixture.tableCalls.some(t=>['ai_projects','ai_tasks'].includes(t)),paid:window.__textCatalogFixture.observed.length})");
 await navigate(false,false);assert.deepEqual(await state(),{workspace:false,multi:false,workspaceCalls:0,nativeCalls:0,advances:0,legacyChat:true,legacyWorkspace:true,paid:0});
 await navigate(true,false);await pause(()=>evaluate("document.querySelector('#workspaceProjectsStatus')?.textContent.includes('версия 0')"));let s=await state();assert(s.workspace&&!s.multi&&s.workspaceCalls>0&&s.nativeCalls===0&&!s.legacyWorkspace&&s.paid===0);
 await navigate(false,true);await pause(()=>evaluate("document.querySelectorAll('#nativeMulti041Models input').length===15"));s=await state();assert(!s.workspace&&s.multi&&s.workspaceCalls===0&&s.nativeCalls>0&&s.legacyWorkspace&&s.advances===0);
 await navigate(true,true,'?workspace-denied=1&cap-denied=1');await pause(()=>evaluate("document.querySelector('#workspaceProjectsStatus')?.textContent.includes('ещё не включено')&&window.__nativeMultiFixture.calls.length>0&&document.querySelector('#nativeMulti041Send')?.disabled"));
 s=await state();assert(s.workspace&&s.multi&&s.workspaceCalls>0&&s.nativeCalls>0&&!s.legacyWorkspace&&s.advances===0&&s.paid===0);
 assert(await evaluate("document.querySelector('#addProject').disabled&&document.querySelector('#nativeMulti041Prompt').disabled"));
 await navigate(true,true,'?other-owner=1');s=await state();assert(!s.workspace&&!s.multi&&s.workspaceCalls===0&&s.nativeCalls===0&&s.legacyWorkspace&&s.legacyChat);
 console.log('COMBINED_WEB_INDEPENDENT_GATES_AND_DENIAL_PASS');
 await navigate(true,true);await pause(()=>evaluate("document.querySelector('#workspaceProjectsStatus')?.textContent.includes('версия 0')&&document.querySelectorAll('#nativeMulti041Models input').length===15"));
 const results=await evaluate('('+ (async function(){
  const q=s=>document.querySelector(s),f=window.__workspaceFixture,n=window.__nativeMultiFixture,t=window.__textCatalogFixture;
  const wait=async(fn,label)=>{for(let i=0;i<180;i++){if(fn())return;await new Promise(r=>setTimeout(r,40));}throw Error('Timeout '+label);};
  const text=(root,label)=>[...q(root).querySelectorAll('button')].find(x=>x.textContent===label);
  q('[data-page="projects"]').click();await wait(()=>!q('#addProject').disabled,'project ready');q('#addProject').click();q('#workspaceName').value='Combined fixture';q('#workspaceDescription').value='Synthetic';q('#dialogConfirm').click();await wait(()=>f.payload.projects.length===1&&!q('#appDialog').open,'project saved');
  const id=f.payload.projects[0].id;text('#projectGrid','Добавить задачу').click();q('#workspaceTaskTitle').value='Combined task';q('#dialogConfirm').click();await wait(()=>f.payload.tasks.length===1&&!q('#appDialog').open,'task saved');
  const prev=f.rpcCalls.length,project=structuredClone(f.payload);
  q('[data-page="multi"]').click();
  q('#nativeMulti041Models input[value="gpt-4-1-mini"]').click();q('#nativeMulti041Models input[value="gemini-2-5-flash-lite"]').click();q('#nativeMulti041Prompt').value='Combined synthetic round';q('#nativeMulti041Send').click();await wait(()=>n.advances.length===2&&!q('#nativeMulti041Send').disabled,'multi round');
  if(JSON.stringify(f.payload)!==JSON.stringify(project)||f.rpcCalls.length!==prev)throw Error('multi altered workspace');
  text('#nativeMulti041Pilot','Удалить').click();await wait(()=>n.chats.size===0,'multi delete');
  if(n.advances.length!==2||t.observed.length)throw Error('unexpected ordinary route');
  q('[data-page="tasks"]').click();await wait(()=>q('.task-check')&&!q('.task-check').disabled,'task retained');q('.task-check').checked=true;q('.task-check').dispatchEvent(new Event('change',{bubbles:true}));await wait(()=>f.payload.tasks[0].done&&!q('.task-check').disabled,'task changed');
  if(f.payload.tasks[0].projectId!==id||n.advances.length!==2||f.tableCalls.some(x=>['ai_projects','ai_tasks','multi_ai_chats','multi_ai_messages'].includes(x)))throw Error('cross-feature legacy route');
  const before=f.rpcCalls.length,nb=n.calls.length;f.changeOwner();
  await wait(()=>q('#addProject').disabled&&q('#nativeMulti041Prompt').disabled&&q('#nativeMulti041Models').querySelectorAll('input').length===0,'owner invalidation');
  if(f.rpcCalls.length!==before||n.calls.length!==nb)throw Error('stale actor request');
  return {project:id===f.payload.projects[0].id,taskDone:f.payload.tasks[0].done,advances:n.advances.length,legacyChat:f.tableCalls.includes('ai_chats'),paid:t.observed.length};
 }).toString()+')()');
 assert.deepEqual(results,{project:true,taskDone:true,advances:2,legacyChat:true,paid:0});
 console.log('COMBINED_WEB_WORKSPACE_MULTI_ISOLATION_OWNER_FENCE_PASS',JSON.stringify(results));
}finally{ws?.close();}
