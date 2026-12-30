// Separate owner-preview panel. No implicit calls, no v1 writer or project CRUD.
import {validTaskValue} from './docs/web-interop-preview/workspace-identity-preview-v2.mjs?v=20261230-065';
const messages={
 denied:'Доступ к закрытому режиму задач не подтверждён.',
 not_enabled:'Стабильные задачи пока выключены.',
 missing:'В приложении пока нет облачной области для этого раздела.',
 unsupported:'Формат существующих данных не поддерживается. Ничего не меняем.',
 legacy_conflict:'Область была изменена старым клиентом. Стабильные идентификаторы не подменяем; запись заблокирована.',
 conflict:'Область уже изменена. Загрузите её заново.',
 refresh_required:'Основа изменилась. Загрузите область заново.',
 not_enrolled:'Нужно отдельно назначить стабильные идентификаторы.',
 invalid_response:'Ответ сервера не подтверждён. Ничего не показываем как сохранённое.',
 invalid:'Проверьте поля и загрузите область заново.',
 unknown:'Результат операции неизвестен. Загрузите область заново; автоматически не повторяем.',
 account_changed:'Аккаунт или сеанс изменился. Данные очищены.',
 unavailable:'Сервер временно недоступен.',
 timeout:'Сервер не ответил. Загрузите область заново.',
 busy:'Дождитесь текущего запроса.',
 not_found:'Задача или проект больше не доступны.',
 task_conflict:'Идентификатор задачи уже использован. Загрузите область заново.',
 mutation_conflict:'Идентификатор изменения уже использован. Загрузите область заново.',
 limit:'Достигнут предел задач. Ничего не меняем.',
 receipt_limit:'Достигнут предел журнала изменений. Ничего не меняем.',
 tombstone_limit:'Достигнут предел удалённых идентификаторов. Ничего не меняем.'
};
export function mountWorkspaceIdentityPreviewV2(root,api,{enabled=false,auth,document:doc=globalThis.document}={}){
 if(!root||enabled!==true||!api||typeof api.read!=='function'||typeof api.enroll!=='function'||typeof api.mutate!=='function')return null;
 const el=(tag,txt)=>{const x=doc.createElement(tag);if(txt!==undefined)x.textContent=txt;return x;};
 let epoch=0,closed=false,busy=false,view=null,sub;
 const heading=el('h2','Закрытый тест стабильных задач'),note=el('p','Только задачи в существующей облачной области. Создание, редактирование, архивирование и удаление самих проектов здесь недоступны. Каждое изменение требует отдельного подтверждения.'),status=el('p','Выберите область для загрузки.'),actions=el('div'),content=el('div'),editor=el('div');
 status.setAttribute('role','status');status.setAttribute('aria-live','polite');root.setAttribute('data-workspace-identity-preview-v2','true');
 function button(label,action,fn,id=null){
  const b=el('button',label);b.type='button';b.className='outline-btn';b.setAttribute('data-action',action);if(id!==null)b.setAttribute('data-task-id',id);b.addEventListener('click',fn);return b;
 }
 const tasks=button('Загрузить стабильные личные задачи','load-stable-tasks',()=>load('tasks')),projects=button('Загрузить стабильные задачи проектов','load-stable-projects',()=>load('projects'));
 actions.append(tasks,projects);
 function buttons(){tasks.disabled=busy;projects.disabled=busy;}
 function resetView(){view=null;content.replaceChildren();editor.replaceChildren();}
 function clear(){epoch++;busy=false;api.invalidate?.();resetView();status.textContent='Аккаунт или сеанс изменился. Данные очищены.';buttons();}
 function start(){if(closed||busy)return null;const mark=epoch;busy=true;buttons();return mark;}
 function current(m){return !closed&&m===epoch;}
 function finish(m){if(current(m)){busy=false;buttons();}}
 function show(r){status.textContent=messages[r?.state]||'Операция не подтверждена сервером.';}
 function field(label,x){const box=el('label',label+' ');box.append(x);return box;}
 function select(label,values){
  const s=el('select');s.setAttribute('aria-label',label);
  for(const [v,t] of values){const o=el('option',t);o.value=v;s.append(o);}return s;
 }
 function textInput(label,value=''){
  const i=el('input');i.type='text';i.maxLength=200;i.value=value;i.setAttribute('aria-label',label);return i;
 }
 function stateFor(kind,r){return {kind,revision:r.revision,mutationId:r.mutationId,groups:r.groups};}
 async function load(kind){
  const mark=start();if(mark===null)return;resetView();status.textContent='Читаем область и проверяем стабильные идентификаторы…';
  try{const r=await api.read(kind);if(!current(mark))return;
   if(r?.state==='ready'&&r.kind===kind&&Array.isArray(r.groups)){
    view=stateFor(kind,r);render(view);status.textContent='Область загружена. Все операции требуют подтверждения.';return;
   }
   if(r?.state==='not_enrolled'&&r.kind===kind&&Number.isSafeInteger(r.taskCount)){
    view=stateFor(kind,r);const box=el('div');box.append(el('p','Задач для назначения идентификаторов: '+r.taskCount+'. Это не изменяет названия, статусы и содержимое задач.'),button('Подготовить назначение UUID','enroll-request',()=>confirmEnroll(view)));content.append(box);status.textContent=messages.not_enrolled;return;
   }
   show(r);
  }catch{if(current(mark))show({state:'unavailable'});}finally{finish(mark);}
 }
 function validView(v){return !closed&&!busy&&view===v;}
 function confirmEnroll(v){
  if(!validView(v))return;
  editor.replaceChildren(el('p','Назначить стабильные UUID только текущей версии этой области? При конфликте мы остановимся.'),
   button('Подтвердить назначение UUID','enroll-confirm',()=>enroll(v)),
   button('Отмена','cancel-action',()=>editor.replaceChildren()));
 }
 async function enroll(v){
  if(!validView(v))return;const mark=start();if(mark===null)return;resetView();status.textContent='Назначаем идентификаторы выбранной версии…';
  try{const r=await api.enroll({kind:v.kind,revision:v.revision,mutationId:v.mutationId,confirmed:true});if(current(mark)){if(r?.state==='enrolled')status.textContent='Идентификаторы назначены. Загрузите область заново.';else show(r);}}
  catch{if(current(mark))show({state:'unknown'});}finally{finish(mark);}
 }
 async function mutate(v,op){
  if(!validView(v))return;const mark=start();if(mark===null)return;resetView();status.textContent='Сохраняем подтверждённое изменение…';
  try{const r=await api.mutate({kind:v.kind,revision:v.revision,mutationId:v.mutationId,operation:op,confirmed:true});if(current(mark)){if(['saved','replayed'].includes(r?.state))status.textContent='Операция подтверждена. Загрузите область заново.';else show(r);}}
  catch{if(current(mark))show({state:'unknown'});}finally{finish(mark);}
 }
 function confirmSimple(v,t,op,label){
  if(!validView(v))return;
  editor.replaceChildren(el('p',label+': «'+t.value.name+'»?'),
   button(op.action==='delete'?'Подтвердить удаление':'Подтвердить отметку',op.action+'-confirm',()=>mutate(v,op),t.id),
   button('Отмена','cancel-action',()=>editor.replaceChildren()));
 }
 function beforeSelect(groups,dest,id){
  const g=groups.find(g=>g.id===dest),choices=[['','В конец']];
  for(const t of g?.tasks||[])if(t.id!==id)choices.push([t.id,(t.slot+1)+'. '+t.value.name]);
  return select('Перед задачей',choices);
 }
 function taskForm(v,g,t=null){
  if(!validView(v))return;const action=t?'edit':'create';
  const title=el('h3',t?'Редактировать задачу':'Добавить задачу'),name=textInput('Название задачи',t?.value.name||''),done=el('input');done.type='checkbox';done.checked=t?.value.done??false;done.setAttribute('aria-label','Выполнена');
  const controls=[title,field('Название',name),field('Выполнена',done)];
  let priority,deadline,before;
  if(v.kind==='projects'){
   priority=select('Приоритет',[['0','0'],['1','1'],['2','2'],['3','3']]);priority.value=String(t?.value.priority??0);
   deadline=el('input');deadline.type='date';deadline.value=t?.value.deadline||'';deadline.setAttribute('aria-label','Срок');
   controls.push(field('Приоритет',priority),field('Срок',deadline));
  }
  if(!t){before=beforeSelect(v.groups,g.id,null);controls.push(field('Перед задачей',before));}
  const submit=button(t?'Подтвердить изменение':'Подтвердить создание',action+'-confirm',()=>{
   if(!validView(v))return;
   const value={name:name.value,done:done.checked};if(v.kind==='projects'){value.priority=Number(priority.value);value.deadline=deadline.value||null;}
   if(!validTaskValue(v.kind,value)){status.textContent='Проверьте название, приоритет и срок задачи.';return;}
   const op=t?{action:'edit',id:t.id,value}:{action:'create',projectId:g.id,beforeId:before.value||null,value};
   return mutate(v,op);
  },t?.id??null);
  controls.push(submit,button('Отмена','cancel-action',()=>editor.replaceChildren()));editor.replaceChildren(...controls);
 }
 function moveForm(v,g,t){
  if(!validView(v))return;
  const dest=select('Проект назначения',v.groups.map(x=>[x.id??'',x.name+(x.archived?' (архив)':'')]));dest.value=g.id??'';
  const beforeBox=el('div');let before;
  const destination=()=>v.kind==='tasks'?null:dest.value;
  const update=()=>{before=beforeSelect(v.groups,destination(),t.id);beforeBox.replaceChildren(field('Перед задачей',before));};
  dest.addEventListener('change',update);update();
  editor.replaceChildren(el('h3','Переместить задачу «'+t.value.name+'»'),field('Куда',dest),beforeBox,
   button('Подтвердить перемещение','move-confirm',()=>mutate(v,{action:'move',id:t.id,projectId:destination(),beforeId:before.value||null}),t.id),
   button('Отмена','cancel-action',()=>editor.replaceChildren()));
 }
 function render(v){
  content.replaceChildren();editor.replaceChildren();
  if(!v.groups.length){content.append(el('p','Нет существующих проектов. Создание проекта этим закрытым режимом не выполняется.'));return;}
  for(const g of v.groups){
   const section=el('section');section.setAttribute('data-project-id',g.id??'');section.append(el('h3',g.name+(g.archived?' · Архив':'')));
   const list=el('ol');
   for(const t of g.tasks){
    const row=el('li');row.setAttribute('data-task-id',t.id);const vtext=(t.value.done?'✓ ':'○ ')+t.value.name+(v.kind==='projects'?' · приоритет '+t.value.priority+(t.value.deadline?' · '+t.value.deadline:''):'');
    row.append(el('p',vtext),
     button('Редактировать','edit-task',()=>taskForm(v,g,t),t.id),
     button(t.value.done?'Снять отметку':'Выполнить','toggle-done',()=>confirmSimple(v,t,{action:'set_done',id:t.id,done:!t.value.done},t.value.done?'Снять отметку':'Отметить выполненной'),t.id),
     button('Переместить','move-task',()=>moveForm(v,g,t),t.id),
     button('Удалить задачу','delete-task',()=>confirmSimple(v,t,{action:'delete',id:t.id},'Удалить задачу'),t.id));
    list.append(row);
   }
   section.append(list,button('Добавить задачу','create-task',()=>taskForm(v,g)));content.append(section);
  }
 }
 root.hidden=false;root.replaceChildren(heading,note,actions,status,content,editor);buttons();
 if(typeof auth?.onAuthStateChange==='function')sub=auth.onAuthStateChange(clear)?.data?.subscription;
 const visibility=()=>{if(doc.hidden)clear();};doc.addEventListener?.('visibilitychange',visibility);
 return {clear,close(){if(closed)return;clear();closed=true;sub?.unsubscribe();doc.removeEventListener?.('visibilitychange',visibility);api.close?.();root.hidden=true;}};
}
