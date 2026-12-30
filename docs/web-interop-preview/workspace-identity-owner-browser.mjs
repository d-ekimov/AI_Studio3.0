import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {readFile} from 'node:fs/promises';
import {resolve,sep} from 'node:path';
const cwd=resolve('.');
const page=createServer(async(q,res)=>{try{
 const pathname=new URL(q.url,'http://127.0.0.1').pathname;
 if(pathname==='/'){res.writeHead(200,{'content-type':'text/html'});return res.end('<!doctype html><title>Workspace fixture</title><main id="fixture-root"></main>');}
 const file=resolve(cwd,'.'+decodeURIComponent(pathname));
 if(!file.startsWith(cwd+sep)||!file.endsWith('.mjs')){res.writeHead(404);return res.end();}
 res.writeHead(200,{'content-type':'application/javascript'});res.end(await readFile(file));
 }catch{res.writeHead(404);res.end();}});
await new Promise(r=>page.listen(0,'127.0.0.1',r));const origin='http://127.0.0.1:'+page.address().port;
const sleep=ms=>new Promise(r=>setTimeout(r,ms));const pause=async fn=>{for(let i=0;i<80;i++){try{const v=await fn();if(v)return v;}catch{}await sleep(250);}throw Error('Browser state not reached');};
let ws;
try{
 const target=await pause(async()=>(await fetch('http://127.0.0.1:9223/json/list').then(r=>r.json())).find(x=>x.type==='page'&&x.webSocketDebuggerUrl));
 ws=new WebSocket(target.webSocketDebuggerUrl);await new Promise((ok,fail)=>{ws.addEventListener('open',ok,{once:true});ws.addEventListener('error',fail,{once:true});});let n=0;const pending=new Map();ws.addEventListener('message',({data})=>{const r=JSON.parse(data);if(r.id&&pending.has(r.id)){pending.get(r.id)(r);pending.delete(r.id);}});const call=(method,params={})=>new Promise((ok,fail)=>{const id=++n;pending.set(id,r=>r.error?fail(Error(r.error.message)):ok(r.result));ws.send(JSON.stringify({id,method,params}));});
 await call('Page.navigate',{url:origin});await pause(async()=>((await call('Runtime.evaluate',{expression:'document.title',returnByValue:true})).result.value==='Workspace fixture'));
 const expression='('+ (async function(){
  const check=(v,m)=>{if(!v)throw Error(m);};
  const delay=ms=>new Promise(r=>setTimeout(r,ms));const until=async(fn,msg)=>{for(let i=0;i<200;i++){const v=fn();if(v)return v;await delay(10);}throw Error(msg);};
  const owner='10000000-0000-4000-8000-000000000001',other='10000000-0000-4000-8000-000000000002',initial='20000000-0000-4000-8000-000000000001';
  const uid=n=>'30000000-0000-4000-8000-'+String(n).padStart(12,'0');
  let user=owner,token='fixture-only-token',counter=0;const subs=new Set(),calls=[];
  const cp=x=>JSON.parse(JSON.stringify(x));
  const workspace={
   tasks:{revision:1,mutation_id:initial,payload:{names:['Same','Same'],done:[1]},ids:null,drift:false},
   projects:{revision:1,mutation_id:initial,payload:[{id:'p1',name:'First Project',description:'D',notes:'N',instructions:'I',archived:false,tasks:[{name:'Same',done:false,priority:3,deadline:'2027-01-03'}]},{id:'p2',name:'Second Project',description:'D2',notes:'N2',instructions:'I2',archived:true,tasks:[{name:'Same',done:true,priority:1,deadline:null}]}],ids:null,drift:false}
  };
  const missing={state:'not_created',currency:'RUB',minorUnits:2,balanceMinor:null,reservedMinor:null,availableMinor:null,funds:[],spendingRestricted:null,depositsRestricted:null,currencyEnabled:false,commercialEnabled:false};
  const source=(kind,w)=>({status:'ready',kind,revision:w.revision,mutation_id:w.mutation_id,payload:cp(w.payload)});
  const identity=(kind,w)=>w.drift?{status:'legacy_conflict',kind,revision:w.revision}:w.ids?{status:'ready',kind,revision:w.revision,mutation_id:w.mutation_id,identities:cp(w.ids)}:{status:'not_enrolled',kind,revision:w.revision,mutation_id:w.mutation_id};
  const json=v=>new Response(JSON.stringify(v),{headers:{'content-type':'application/json'}});
  const identityFor=(kind,w)=>{
   const ids=[];if(kind==='tasks'){for(let i=0;i<w.payload.names.length;i++)ids.push({project_id:null,slot:i,task_id:uid(++counter)});}
   else for(const p of w.payload)for(let i=0;i<p.tasks.length;i++)ids.push({project_id:p.id,slot:i,task_id:uid(++counter)});return ids;
  };
  function mutate(kind,w,body){
   check(w.ids&&body.p_revision===w.revision&&body.p_expected_mutation===w.mutation_id,'wrong CAS');
   const op=body.p_operation;const groups=kind==='tasks'?[{id:null,rows:w.payload.names.map((name,i)=>({name,done:w.payload.done.includes(i)}))}]:w.payload.map(p=>({id:p.id,rows:cp(p.tasks)}));
   for(const g of groups)g.items=g.rows.map((v,i)=>({id:w.ids.find(x=>x.project_id===g.id&&x.slot===i).task_id,v}));
   let g=groups.find(g=>g.items.some(t=>t.id===op.id)),i=g?.items.findIndex(t=>t.id===op.id);
   let item;
   if(op.action==='create'||op.action==='move'){
    if(op.action==='move'){check(g&&i>=0,'move source');item=g.items.splice(i,1)[0];}else item={id:op.id,v:cp(op.value)};
    const dest=groups.find(x=>x.id===op.projectId);check(dest,'dest');
    const before=op.beforeId===null?dest.items.length:dest.items.findIndex(t=>t.id===op.beforeId);check(before>=0,'before');
    dest.items.splice(before,0,item);
   }else{check(g&&i>=0,'task source');if(op.action==='edit')g.items[i].v=cp(op.value);else if(op.action==='set_done')g.items[i].v.done=op.done;else if(op.action==='delete')g.items.splice(i,1);else throw Error('operation');}
   if(kind==='tasks')w.payload={names:groups[0].items.map(t=>t.v.name),done:groups[0].items.flatMap((t,i)=>t.v.done?[i]:[])};
   else w.payload=w.payload.map(p=>({...p,tasks:groups.find(g=>g.id===p.id).items.map(t=>t.v)}));
   w.ids=groups.flatMap(g=>g.items.map((t,slot)=>({project_id:g.id,slot,task_id:t.id})));w.revision++;w.mutation_id=body.p_mutation;
   return {status:'saved',kind,revision:w.revision,mutation_id:body.p_mutation,task_id:op.id};
  }
  const client={supabaseUrl:'https://fixture.supabase.co',supabaseKey:'sb_publishable_fixture',auth:{
   getSession:async()=>({data:{session:{user:{id:user},access_token:token}}}),
   getUser:async()=>({data:{user:{id:user}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1',nextLevel:'aal1'}})},
   onAuthStateChange:fn=>{subs.add(fn);return {data:{subscription:{unsubscribe(){subs.delete(fn);}}}};}
  },rpc:async(name,body)=>{calls.push({name,body,transport:'sdk'});check(name==='ai_mobile_workspace_read_v1','unexpected SDK RPC');return {data:source(body.p_kind,workspace[body.p_kind])};}};
  const nativeFetch=globalThis.fetch;
  globalThis.fetch=async(url,init)=>{
   const u=new URL(url,location.href);
   if(u.origin===location.origin)return nativeFetch(url,init);
   check(u.origin==='https://fixture.supabase.co','external request forbidden');check(init.method==='POST'&&init.cache==='no-store'&&init.credentials==='omit'&&init.redirect==='error','request scope');
   check(init.headers.Authorization==='Bearer '+token||init.headers.authorization==='Bearer '+token,'token binding');
   const name=u.pathname.split('/').at(-1),body=JSON.parse(init.body);calls.push({name,body,transport:'fetch'});
   if(name==='ravdic_wallet_snapshot_v1'){check(body.p_expected===owner,'wallet identity');return json(missing);}
   check(body.p_expected_user===owner,'workspace identity');const w=workspace[body.p_kind];check(w,'kind');
   if(name==='ai_mobile_workspace_identity_read_v2')return json(identity(body.p_kind,w));
   if(name==='ai_mobile_workspace_read_v1')return json(source(body.p_kind,w));
   if(name==='ai_mobile_workspace_identity_enroll_v2'){check(!w.ids&&body.p_revision===w.revision&&body.p_mutation===w.mutation_id,'enroll base');w.ids=identityFor(body.p_kind,w);return json(identity(body.p_kind,w));}
   if(name==='ai_mobile_workspace_identity_mutate_v2')return json(mutate(body.p_kind,w,body));
   throw Error('unexpected RPC '+name);
  };
  const mod=await import('/owner-preview-bootstrap.mjs'),root=document.querySelector('#fixture-root');
  check(mod.OWNER_STABLE_WORKSPACE_ENABLED===false,'compile flag');
  const getText=(txt,inside=root)=>[...inside.querySelectorAll('button')].find(x=>x.textContent===txt);
  let ctl=mod.mountOwnerPreviewPage(root,client,{enabled:true,legacyEnabled:false,document});
  getText('Открыть закрытые функции').click();await until(()=>root.textContent.includes('Доступ подтверждён.'),'owner gate');
  check(!root.querySelector('[data-workspace-identity-preview-v2]'),'new panel default enabled');
  check(calls.length===1&&calls[0].name==='ravdic_wallet_snapshot_v1','implicit new calls');
  getText('Загрузить задачи').click();await until(()=>calls.some(c=>c.transport==='sdk'&&c.name==='ai_mobile_workspace_read_v1'),'old v1 read');
  check(!calls.some(c=>c.name.includes('identity_')),'old pilot fallback');
  ctl.close();root.replaceChildren();
  ctl=mod.mountOwnerPreviewPage(root,client,{enabled:true,stableWorkspaceEnabled:true,legacyEnabled:false,document});
  getText('Открыть закрытые функции').click();const panel=await until(()=>root.querySelector('[data-workspace-identity-preview-v2]'),'new panel after gate');
  check(!calls.some(c=>c.name.includes('identity_')),'implicit stable fetch');
  const by=(action,id=null)=>panel.querySelector('button[data-action="'+action+'"]'+(id===null?'':'[data-task-id="'+id+'"]'));
  const click=(action,id=null)=>{const button=by(action,id);check(button,'missing '+action);button.click();};
  const status=()=>panel.querySelector('[role=status]')?.textContent||'';
  const load=async(kind)=>{click(kind==='tasks'?'load-stable-tasks':'load-stable-projects');await until(()=>status().includes('Область загружена')||status().includes('назначить стабильные')||status().includes('изменена старым'),'workspace load');};
  const saved=async()=>{await until(()=>status().includes('Операция подтверждена'), 'mutation saved');check(!panel.querySelector('[data-task-id]'),'stale view remained after mutation');};
  const writes=()=>calls.filter(x=>x.name==='ai_mobile_workspace_identity_mutate_v2');const enrolls=()=>calls.filter(x=>x.name==='ai_mobile_workspace_identity_enroll_v2');const last=()=>writes().at(-1).body.p_operation;
  await load('tasks');check(enrolls().length===0,'automatic enroll');click('enroll-request');check(enrolls().length===0,'unconfirmed enroll');click('enroll-confirm');await until(()=>status().includes('Идентификаторы назначены'),'enroll success');await load('tasks');
  const [id0,id1]=workspace.tasks.ids.map(x=>x.task_id);
  click('toggle-done',id1);check(writes().length===0,'unconfirmed done write');click('set_done-confirm',id1);await saved();check(last().id===id1&&last().action==='set_done'&&last().done===false,'duplicate name targeted wrong UUID');
  await load('tasks');click('create-task');panel.querySelector('input[aria-label="Название задачи"]').value='Created browser';panel.querySelector('select[aria-label="Перед задачей"]').value=id1;click('create-confirm');await saved();const fresh=last().id;check(last().action==='create'&&last().beforeId===id1&&fresh!==id0&&fresh!==id1,'create exact before');
  await load('tasks');click('edit-task',fresh);panel.querySelector('input[aria-label="Название задачи"]').value='Edited browser';click('edit-confirm',fresh);await saved();check(last().action==='edit'&&last().id===fresh&&last().value.name==='Edited browser','edit exact ID');
  await load('tasks');click('move-task',fresh);panel.querySelector('select[aria-label="Перед задачей"]').value=id0;click('move-confirm',fresh);await saved();check(last().action==='move'&&last().id===fresh&&last().beforeId===id0,'reorder exact ID');
  await load('tasks');click('delete-task',fresh);check(writes().length===4,'unconfirmed delete');click('delete-confirm',fresh);await saved();check(last().action==='delete'&&last().id===fresh&&!workspace.tasks.ids.some(x=>x.task_id===fresh),'delete exact ID');
  await load('projects');click('enroll-request');click('enroll-confirm');await until(()=>status().includes('Идентификаторы назначены'),'project enroll');await load('projects');
  const [p0,p1]=workspace.projects.ids.map(x=>x.task_id);const originals=workspace.projects.payload.map(p=>({...p,tasks:undefined}));
  click('move-task',p0);const dest=panel.querySelector('select[aria-label="Проект назначения"]');dest.value='p2';dest.dispatchEvent(new Event('change'));panel.querySelector('select[aria-label="Перед задачей"]').value=p1;click('move-confirm',p0);await saved();
  check(last().id===p0&&last().projectId==='p2'&&last().beforeId===p1,'project exact move');check(workspace.projects.payload[1].tasks[0].priority===3&&workspace.projects.payload[1].tasks[0].deadline==='2027-01-03','project metadata lost');
  await load('projects');click('edit-task',p0);panel.querySelector('select[aria-label="Приоритет"]').value='2';panel.querySelector('input[aria-label="Срок"]').value='2027-02-02';click('edit-confirm',p0);await saved();check(last().value.priority===2&&last().value.deadline==='2027-02-02','project edit fields');
  check(JSON.stringify(workspace.projects.payload.map(p=>({...p,tasks:undefined})))===JSON.stringify(originals),'project CRUD attempted');
  workspace.tasks.drift=true;await load('tasks');check(status().includes('изменена старым')&&!by('enroll-request')&&!by('create-task')&&!panel.querySelector('[data-task-id]'),'drift controls visible');
  check(enrolls().length===2&&writes().length===7&&!calls.some(c=>c.name==='ai_mobile_workspace_write_v1'),'unexpected requests');
  user=other;token='other-fixture-token';for(const cb of [...subs])cb();check(!root.querySelector('[data-workspace-identity-preview-v2]'),'account change retained UI');
  ctl.close();globalThis.fetch=nativeFetch;
  return {mutations:writes().length,enrollments:enrolls().length,legacyWrite:false,defaultOff:true,driftBlocked:true,accountCleared:true};
 }).toString()+')()';
 const r=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(r.exceptionDetails)throw Error('Browser fixture: '+(r.exceptionDetails.exception?.description||r.exceptionDetails.text));const v=r.result.value;
 assert.deepEqual(v,{mutations:7,enrollments:2,legacyWrite:false,defaultOff:true,driftBlocked:true,accountCleared:true});
 console.log('WORKSPACE_V2_ACTUAL_OWNER_PREVIEW_BROWSER_PASS',JSON.stringify(v));
}finally{ws?.close();page.close();}
