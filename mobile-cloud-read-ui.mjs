import {createCloudReadPreview} from './docs/web-interop-preview/cloud-read-preview.mjs';
const MOBILE_CLOUD_WEB_PREVIEW=false;
const MOBILE_CLOUD_WEB_EDIT_PREVIEW=false;
const msg={not_enabled:'Синхронизация в этой версии пока выключена.',denied:'Доступ к данным аккаунта не подтверждён.',account_changed:'Аккаунт изменился. Загрузите данные заново.',invalid_response:'Ответ сервера не подтверждён.',unavailable:'Облачные данные временно недоступны.'};
export function mountMobileCloudRead(root,api,{enabled=false,editEnabled=false,auth,document:doc=globalThis.document}={}){
 if(!root||enabled!==true||!api)return null;
 const canEdit=editEnabled===true&&typeof api.editChatMetadata==='function'&&typeof api.setTaskDone==='function';
 const el=(tag,text)=>{const e=doc.createElement(tag);if(text!==undefined)e.textContent=text;return e;};
 let epoch=0,busy=false,closed=false,rows=[],cursor=null,subscription;
 const title=el('h2','Облачные данные приложения'),note=el('p',canEdit?'Личные данные из мобильного приложения. Только названия, закрепление, архив и отметки задач; без импорта, генерации или удаления.':'Личные данные из мобильного приложения. Только просмотр, без импорта, изменения или удаления.'),status=el('p','Выберите раздел.');status.setAttribute('role','status');status.setAttribute('aria-live','polite');
 const actions=el('div'),list=el('div'),detail=el('div'),workspace=el('div');
 function button(label,fn){const b=el('button',label);b.type='button';b.className='outline-btn';b.addEventListener('click',fn);return b;}
 const chats=button('Загрузить переписки',()=>loadChats(false)),more=button('Следующие переписки',()=>loadChats(true)),projects=button('Загрузить проекты',()=>loadWork('projects')),tasks=button('Загрузить задачи',()=>loadWork('tasks')),templates=button('Загрузить шаблоны',()=>loadWork('templates'));
 const controls=[chats,more,projects,tasks,templates];actions.append(...controls);
 function buttons(){for(const x of controls)x.disabled=busy;more.hidden=!cursor;}
 function error(r){if(r?.state==='account_changed')clear();status.textContent=msg[r?.state]||'Не удалось подтвердить данные.';}
 function clear(){epoch++;api.invalidate();busy=false;rows=[];cursor=null;list.replaceChildren();detail.replaceChildren();workspace.replaceChildren();status.textContent='Данные очищены. Обновите после входа.';buttons();}
 function begin(){if(busy||closed)return null;busy=true;status.textContent='Проверяем текущий аккаунт…';buttons();return epoch;}
 function current(r){return !closed&&r===epoch;}
 function finish(r){if(current(r)){busy=false;buttons();render();}}
 function render(){
  list.replaceChildren();
  if(rows.length)list.append(el('h3','Переписки из мобильного приложения'));
  for(const row of rows){const p=row.payload,box=el('article'),open=button(p.title,()=>select(row.id));open.disabled=busy;
   box.append(open,el('small',p.model+(p.archived?' · архив':'')+(p.pinned?' · закреплено':'')));list.append(box);}
 }
 function select(id){
  if(busy||closed)return;const row=rows.find(r=>r.id===id);detail.replaceChildren();if(!row)return;
  const p=row.payload;detail.append(el('h3',p.title),el('p',p.model),button('Закрыть переписку',()=>detail.replaceChildren()));
  if(canEdit){const input=el('input');input.type='text';input.maxLength=200;input.value=p.title;input.setAttribute('aria-label','Новое название переписки');detail.append(input,button('Сохранить название',()=>editChat(row,{title:input.value})),button(p.pinned?'Открепить':'Закрепить',()=>editChat(row,{pinned:!p.pinned})),button(p.archived?'Вернуть из архива':'Архивировать',()=>editChat(row,{archived:!p.archived})));}
  if(p.uncertain||p.error)detail.append(el('p','У этой переписки есть неподтверждённое состояние.'));
  for(let i=0;i<p.messages.length;i++){const m=el('div');m.append(el('strong',p.roles[i]==='user'?'Вы':'ИИ'),el('p',p.messages[i]));detail.append(m);}
  if(p.attachments.length){detail.append(el('h4','Вложения (только сведения)'));for(const f of p.attachments)detail.append(el('p',f.name+' · '+f.size+' байт'));}
 }
 async function loadChats(next){
  if(next&&!cursor)return;const rev=begin();if(rev===null)return;if(!next){rows=[];cursor=null;detail.replaceChildren();render();}
  try{const r=await api.listChats({after:next?cursor:null,maxPages:1});if(!current(rev))return;if(r.state!=='ok'){error(r);return;}
   const ids=new Set(rows.map(x=>x.id));if(r.rows.some(x=>{if(ids.has(x.id))return true;ids.add(x.id);return false;})){error({state:'invalid_response'});return;}
   rows.push(...r.rows);cursor=r.nextAfter;status.textContent=rows.length?'Переписки загружены.':'На этой странице нет активных переписок.';
  }catch{if(current(rev))error();}finally{finish(rev);}
 }
 function editResult(r){
  if(r.state==='account_changed'){clear();status.textContent=msg.account_changed;return;}
  if(['saved','replayed'].includes(r.state))status.textContent='Сохранено. Обновите список, чтобы получить новую версию.';
  else if(['conflict','deleted','deleting','refresh_required'].includes(r.state))status.textContent='Данные изменились на другом устройстве. Обновите список; перезаписи не было.';
  else status.textContent='Результат не подтверждён. Обновите список, не повторяйте автоматически.';
 }
 async function editChat(row,changes){
  if(!canEdit)return;const rev=begin();if(rev===null)return;detail.replaceChildren();
  try{const r=await api.editChatMetadata(row.id,row.revision,changes,{confirmed:true});if(!current(rev))return;rows=[];cursor=null;editResult(r);}
  catch{if(current(rev)){rows=[];cursor=null;editResult({state:'unknown'});}}finally{finish(rev);}
 }
 async function editTask(kind,revision,index,done,projectId=null){
  if(!canEdit)return;const rev=begin();if(rev===null)return;workspace.replaceChildren();
  try{const r=await api.setTaskDone({kind,revision,index,done,projectId,confirmed:true});if(current(rev))editResult(r);}
  catch{if(current(rev))editResult({state:'unknown'});}finally{finish(rev);}
 }
 function workRows(kind,payload,revision){
  workspace.append(el('h3',kind==='projects'?'Проекты':kind==='tasks'?'Задачи':'Шаблоны'));
  if(kind==='projects'){for(const p of payload){const box=el('article');box.append(el('h4',p.name),el('p',p.description),el('p',p.notes),el('p',p.instructions));if(p.archived)box.append(el('small','Архив'));for(let i=0;i<p.tasks.length;i++){const t=p.tasks[i];box.append(el('p',(t.done?'✓ ':'○ ')+t.name+' · приоритет '+t.priority+(t.deadline?' · '+t.deadline:'')));if(canEdit)box.append(button('Задача №'+(i+1)+' · '+(t.done?'Снять отметку':'Выполнить'),()=>editTask(kind,revision,i,!t.done,p.id)));}workspace.append(box);}return payload.length;}
  if(kind==='tasks'){const done=new Set(payload.done);for(let i=0;i<payload.names.length;i++){workspace.append(el('p',(done.has(i)?'✓ ':'○ ')+payload.names[i]));if(canEdit)workspace.append(button('Задача №'+(i+1)+' · '+(done.has(i)?'Снять отметку':'Выполнить'),()=>editTask(kind,revision,i,!done.has(i))));}return payload.names.length;}
  for(const p of payload)workspace.append(el('p',p.name+' · '+p.modelId+' · '+p.role));return payload.length;
 }
 async function loadWork(kind){
  const rev=begin();if(rev===null)return;workspace.replaceChildren();
  try{const r=await api.readWorkspace(kind);if(!current(rev))return;
   if(r.state==='missing'){status.textContent='Облачная запись пока не создана.';return;}
   if(r.state!=='ok'){error(r);return;}status.textContent=workRows(kind,r.payload,r.revision)?'Облачные данные загружены.':'Список пуст.';
  }catch{if(current(rev))error();}finally{finish(rev);}
 }
 root.hidden=false;root.replaceChildren(title,note,actions,status,list,detail,workspace);buttons();
 if(typeof auth?.onAuthStateChange==='function')subscription=auth.onAuthStateChange(clear)?.data?.subscription;
 const visibility=()=>{if(doc.hidden)clear();};doc.addEventListener?.('visibilitychange',visibility);
 return {clear,close(){clear();closed=true;subscription?.unsubscribe();doc.removeEventListener?.('visibilitychange',visibility);root.hidden=true;}};
}
if(typeof window!=='undefined'&&MOBILE_CLOUD_WEB_PREVIEW){
 const client=window.aiStudioSupabase,root=document.querySelector('#mobileCloudReadPreview');
 if(client&&root){const ctl=mountMobileCloudRead(root,createCloudReadPreview(client,{enabled:true,editEnabled:MOBILE_CLOUD_WEB_EDIT_PREVIEW}),{enabled:true,editEnabled:MOBILE_CLOUD_WEB_EDIT_PREVIEW,auth:client.auth});window.addEventListener('pagehide',()=>ctl?.clear());}
}
