import {createNativeMultiClient} from './shared-native-multi-client.mjs';
import {createNativeMulti041Transport} from './native-multi-041-web-transport.mjs';
import {familyTitles} from './web-text-model-routing.mjs';
const TERMINAL=new Set(['completed','stopped']);
const ACTIVE=new Set(['ready','claimed','settlement_unknown','receipt_unconfirmed']);
const statuses={ready:'Ожидает продолжения',claimed:'Ответ выполняется',completed:'Раунд завершён',stopped:'Раунд остановлен',settlement_unknown:'Исход запроса не подтверждён',receipt_unconfirmed:'Создание не подтверждено'};
export function mountNativeMulti041Pilot(page,client,{enabled=false,getOwner,document:doc=globalThis.document,confirm=globalThis.confirm,onError=()=>{}}={}){
 if(!page||enabled!==true)return null;
 const node=(tag,text)=>{const e=doc.createElement(tag);if(text!==undefined)e.textContent=text;return e;};
 const root=node('section');root.id='nativeMulti041Pilot';
 const heading=node('h2','Серверный Мульти-ИИ · закрытая проверка');
 const note=node('p','Модели отвечают по очереди. Только текст; файлы, поиск и старая история остаются в прежнем режиме. Новый раунд запускается только по твоей команде.');
 const status=node('p','Проверяем доступ…');status.setAttribute('role','status');
 const list=node('div');list.id='nativeMulti041ChatList';const choices=node('div');choices.id='nativeMulti041Models';
 const order=node('ol');order.id='nativeMulti041Order';const messages=node('div');messages.id='nativeMulti041Messages';
 const controls=node('div');controls.id='nativeMulti041Controls';
 const prompt=node('textarea');prompt.id='nativeMulti041Prompt';prompt.maxLength=12000;prompt.placeholder='Общий запрос для участников';
 let epoch=0,ready=false,busy=false,running=false,controlBusy=false,stopLocal=false,rows=[],listConfirmed=false,selection=[],history=[],current=null,round=null,models=[];
 let transport,api;
 const button=(label,fn,key)=>{const b=node('button',label);b.type='button';b.className='outline-btn';if(key)b.id=key;b.addEventListener('click',fn);return b;};
 const reload=button('Обновить список и модели',load,'nativeMulti041Reload'),fresh=button('Новый диалог',newChat,'nativeMulti041New'),send=button('Начать обсуждение',start,'nativeMulti041Send');
 const error=message=>{status.textContent=message;onError(message);};
 const blocked=()=>round&&ACTIVE.has(round.status);
 const currentEpoch=e=>e===epoch;
 function invalidate(){
  epoch++;ready=false;busy=false;running=false;controlBusy=false;stopLocal=true;rows=[];listConfirmed=false;selection=[];models=[];history=[];current=null;round=null;prompt.value='';
  status.textContent='Доступ не подтверждён. Обнови каталог после входа.';render();
 }
 transport=createNativeMulti041Transport(client,{enabled:true,getOwner,onInvalidate:invalidate});
 api=createNativeMultiClient(transport.post,{owner:getOwner()});
 for(const child of [...page.children]){child.hidden=true;child.style.display='none';}
 page.append(root);root.append(heading,note,reload,fresh,status,list,node('h3','Участники по порядку'),choices,order,prompt,send,controls,messages);
 function update(){
  reload.disabled=busy||running||controlBusy;fresh.disabled=!ready||busy||running||controlBusy||!!blocked();
  prompt.disabled=!ready||busy||running||controlBusy||!!blocked();
  send.disabled=prompt.disabled||selection.length<2||selection.length>15;
 }
 function renderChoices(){
  choices.replaceChildren();for(const [family,title] of Object.entries(familyTitles)){
   const group=node('fieldset');group.append(node('legend',title));
   for(const m of models.filter(x=>x.family===family)){
    const label=node('label'),input=node('input');input.type='checkbox';input.value=m.id;input.checked=selection.includes(m.id);input.disabled=!ready||busy||running||controlBusy||!!blocked()||!m.available;
    input.addEventListener('change',()=>{if(input.checked&&!selection.includes(m.id))selection.push(m.id);else if(!input.checked)selection=selection.filter(x=>x!==m.id);renderOrder();update();});
    label.append(input,node('span',m.name+(m.available?'':' · недоступна')));group.append(label);
   }choices.append(group);
  }renderOrder();
 }
 function renderOrder(){
  order.replaceChildren();selection.forEach((id,index)=>{const row=node('li',models.find(m=>m.id===id)?.name||id);
   if(!busy&&!running&&!controlBusy&&!blocked()){
    const up=button('↑',()=>{if(index>0){[selection[index-1],selection[index]]=[selection[index],selection[index-1]];renderOrder();}});
    const down=button('↓',()=>{if(index+1<selection.length){[selection[index+1],selection[index]]=[selection[index],selection[index+1]];renderOrder();}});
    up.disabled=index===0;down.disabled=index===selection.length-1;row.append(up,down);
   }order.append(row);
  });
 }
 function deleteConfirmed(row){
  if(!listConfirmed||!rows.includes(row))return false;
  const sameChat=rows.filter(x=>x.chat_id===row.chat_id);
  if(!sameChat.every(x=>TERMINAL.has(x.round_status)||x.round_id==null&&x.round_status==null))return false;
  if(current?.chat===row.chat_id&&round){
   if(!TERMINAL.has(round.status))return false;
   if(!sameChat.some(x=>x.branch_id===current.branch&&x.round_id===round.id&&x.round_status===round.status))return false;
  }
  return true;
 }
 function renderList(){
  list.replaceChildren();for(const row of rows){
   const item=node('div');item.className='multi-chat-row';
   const open=button(row.title||'Новый диалог',()=>openChat(row));open.disabled=busy||running||controlBusy||!!blocked();
   const remove=button('Удалить',()=>deleteChat(row));remove.disabled=!ready||busy||running||controlBusy||!deleteConfirmed(row);
   const rename=button('Название',()=>renameChat(row));rename.disabled=busy||running||controlBusy||!!blocked();
   item.append(open,rename,remove);list.append(item);
  }
  if(!rows.length)list.append(node('p','Серверных диалогов пока нет.'));
 }
 function renderMessages(){
  messages.replaceChildren();for(const m of history){const entry=node('article');entry.append(node('strong',m.role==='user'?'Ты':m.speaker||models.find(x=>x.id===m.participant_id)?.name||'Модель'),node('p',m.content));messages.append(entry);}
  if(round&&round.status!=='receipt_unconfirmed'){
   if(!history.some(m=>m.round_id===round.id&&m.role==='user')){const entry=node('article');entry.append(node('strong','Ты · сервер подтвердил раунд'),node('p',round.prompt));messages.append(entry);}
   for(const reply of round.replies||[]){
    if(history.some(m=>m.round_id===round.id&&m.role==='assistant'&&m.participant_id===reply.modelId))continue;
    const entry=node('article');entry.append(node('strong',round.participants.find(p=>p.modelId===reply.modelId)?.name||reply.modelId),node('p',reply.text));messages.append(entry);
   }
  }
 }
 function renderControls(){
  controls.replaceChildren();if(!round)return;
  controls.append(node('p',(statuses[round.status]||'Проверка состояния')+(round.interrupted?' · автоматическое продолжение отключено':'')));
  if(round.participants)controls.append(node('p','Ответы: '+(round.replies?.length??0)+' из '+round.participants.length));
  const check=button('Проверить состояние',checkRound);check.disabled=busy||running||controlBusy;controls.append(check);
  if(round.status==='ready'&&!round.interrupted){const next=button('Продолжить обсуждение',()=>executeRound(round));next.disabled=busy||running||controlBusy;controls.append(next);}
  if(['ready','claimed'].includes(round.status)){const stop=button('Остановить',stopRound);stop.disabled=controlBusy||(!running&&busy);controls.append(stop);}
  if(round.canResume&&!round.interrupted){const b=button('Возобновить',()=>controlRound('resume'));b.disabled=busy||running||controlBusy;controls.append(b);}
  if(round.canRetry&&!round.interrupted){const b=button('Разрешить повтор',()=>controlRound('retry',true));b.disabled=busy||running||controlBusy;controls.append(b);}
  if(round.canSkip&&!round.interrupted){const b=button('Пропустить',()=>controlRound('skip'));b.disabled=busy||running||controlBusy;controls.append(b);}
  if(round.canReconcile&&!round.interrupted){const b=button('Подтвердить пропуск неизвестного ответа',()=>controlRound('reconcile',true));b.disabled=busy||running||controlBusy;controls.append(b);}
 }
 function render(){update();renderChoices();renderList();renderMessages();renderControls();}
 function scope(r,c=current){return !!r&&!!c&&r.chatId===c.chat&&r.branchId===c.branch;}
 async function refreshList(e){if(!currentEpoch(e))return false;listConfirmed=false;const next=await api.listAll();if(!currentEpoch(e))return false;rows=next;listConfirmed=true;return true;}
 async function refreshHistory(e){
  if(!current||!transport.hasBranch(current.chat,current.branch))return;
  const c=current,next=await api.restoreAll(c.chat,c.branch);if(currentEpoch(e)&&current===c)history=next;
 }
 async function load(){
  if(busy||running||controlBusy)return;
  const e=++epoch;busy=true;ready=false;render();status.textContent='Проверяем серверный доступ…';
  try{await api.capabilities();await api.models();if(!currentEpoch(e))return;models=transport.models();selection=selection.filter(id=>models.some(m=>m.id===id&&m.available));await refreshList(e);if(!currentEpoch(e))return;ready=true;status.textContent='Серверный Мульти-ИИ доступен.';}
  catch{if(currentEpoch(e))error('Серверный Мульти-ИИ недоступен. Старый маршрут не запускается вместо него.');}
  finally{if(currentEpoch(e)){busy=false;render();}}
 }
 function newChat(){if(!ready||busy||running||controlBusy||blocked())return;current=null;round=null;history=[];prompt.value='';status.textContent='Выбери участников и напиши запрос.';render();}
 async function openChat(row){
  if(!ready||busy||running||controlBusy||blocked()||!rows.includes(row))return;
  const e=epoch;busy=true;render();
  try{
   const next=await api.restoreAll(row.chat_id,row.branch_id),r=row.round_id?await api.status(row.round_id):null;
   if(!currentEpoch(e))return;if(r&&(r.chatId!==row.chat_id||r.branchId!==row.branch_id))throw Error('scope');
   current={chat:row.chat_id,branch:row.branch_id};history=next;round=r;
   selection=row.participants.map(p=>p.modelId).filter(id=>models.some(m=>m.id===id));prompt.value='';status.textContent='Серверная история загружена.';
  }catch{if(currentEpoch(e))error('История не подтверждена сервером.');}finally{if(currentEpoch(e)){busy=false;render();}}
 }
 async function deleteChat(row){
  if(!ready||busy||running||controlBusy||!deleteConfirmed(row))return;
  if(!confirm('Удалить этот диалог и все его ветки с сервера?'))return;
  const e=epoch;busy=true;render();
  try{
   await api.remove([row.chat_id],true);await refreshList(e);if(!currentEpoch(e))return;
   if(rows.some(x=>x.chat_id===row.chat_id))throw Error('still present');
   if(current?.chat===row.chat_id){current=null;round=null;history=[];prompt.value='';}
   status.textContent='Сервер подтвердил удаление диалога.';
  }catch{if(currentEpoch(e))error('Удаление или обновление списка не подтверждено. Проверь серверный список; повтор автоматически не выполняется.');}finally{if(currentEpoch(e)){busy=false;render();}}
 }
 async function renameChat(row){
  if(!ready||busy||running||controlBusy||!rows.includes(row))return;
  const title=globalThis.prompt?.('Новое название',row.title||'')?.trim();if(!title||title.length>120)return;
  const e=epoch;busy=true;render();try{await api.rename(row.chat_id,title);await refreshList(e);if(currentEpoch(e))status.textContent='Название подтверждено сервером.';}catch{if(currentEpoch(e))error('Название не подтверждено.');}finally{if(currentEpoch(e)){busy=false;render();}}
 }
 async function checkRound(){
  if(!round||busy||running||controlBusy)return;
  const e=epoch,c=current,id=round.id;busy=true;render();
  try{const r=await api.status(id);if(!currentEpoch(e)||current!==c)return;if(!scope(r,c))throw Error('scope');round=r;await refreshList(e);await refreshHistory(e);if(currentEpoch(e))status.textContent='Состояние подтверждено; автоматический запуск не производится.';}
  catch{if(currentEpoch(e))error('Раунд пока не подтверждён. Повтори проверку, не создавая новый запрос.');}
  finally{if(currentEpoch(e)){busy=false;render();}}
 }
 async function start(){
  if(!ready||busy||running||controlBusy||blocked()||selection.length<2||selection.length>15)return;
  const text=prompt.value.trim();if(!text||text.length>12000){error('Напиши запрос до 12000 символов.');return;}
  const e=epoch;busy=true;render();let next=null;
  try{
   const participants=api.participants(selection);
   const r=await api.start({...(current?{chatId:current.chat,branchId:current.branch}:{}),prompt:text,participants,sequential:true,sharePreviousRounds:true});
   if(!currentEpoch(e))return;
   if(current&&!scope(r,current))throw Error('scope');
   current={chat:r.chatId,branch:r.branchId};round=r;
   if(r.status==='receipt_unconfirmed'||r.interrupted){status.textContent='Создание или состояние раунда требует проверки. Новый запрос не отправляется.';return;}
   prompt.value='';await refreshList(e);if(!currentEpoch(e))return;await refreshHistory(e);if(!currentEpoch(e))return;
   if(r.status==='ready')next=r;
  }catch{if(currentEpoch(e))error('Раунд не подтверждён; проверь список, не повторяй запрос автоматически.');}
  finally{if(currentEpoch(e)){busy=false;render();}}
  if(next&&currentEpoch(e))await executeRound(next);
 }
 async function executeRound(snapshot){
  if(!ready||busy||running||controlBusy||!round||snapshot.id!==round.id||!scope(snapshot)||snapshot.status!=='ready'||snapshot.interrupted)return;
  const e=epoch,c=current;running=true;stopLocal=false;render();status.textContent='Модели отвечают по очереди…';
  try{
   transport.beginAdvance(snapshot);
   const r=await api.run(snapshot,async next=>{if(!currentEpoch(e)||current!==c||stopLocal)throw Error('halt');if(!scope(next,c))throw Error('scope');round=next;renderMessages();renderControls();});
   if(!currentEpoch(e)||current!==c)return;if(!scope(r,c))throw Error('scope');round=r;
   status.textContent=r.interrupted?'Автоматическое продолжение остановлено; проверь состояние.':'Сервер подтвердил состояние раунда.';
  }catch{
   if(currentEpoch(e)&&current===c){round={...round,interrupted:true};try{const r=await api.status(snapshot.id);if(currentEpoch(e)&&current===c&&scope(r,c))round={...r,interrupted:true};}catch{}error('Раунд остановлен на проверке; автоматического повтора нет.');}
  }finally{
   transport.endAdvance();if(currentEpoch(e)&&current===c){running=false;try{await refreshList(e);await refreshHistory(e);}catch{error('Обновление истории не подтверждено.');}if(currentEpoch(e))render();}
  }
 }
 async function stopRound(){
  if(!round||controlBusy||!['ready','claimed'].includes(round.status))return;
  const e=epoch,c=current,snapshot=round,idle=!running;stopLocal=true;transport.endAdvance();controlBusy=true;
  if(idle){listConfirmed=false;render();}else renderControls();
  try{
   const r=await api.control(snapshot,'stop');
   if(!currentEpoch(e)||current!==c)return;
   if(!scope(r,c))throw Error('scope');
   round=r;
   if(idle){
    try{
     if(!await refreshList(e)||!currentEpoch(e)||current!==c)return;
     const row=rows.find(x=>x.chat_id===c.chat&&x.branch_id===c.branch);
     status.textContent=row&&deleteConfirmed(row)?'Сервер подтвердил остановку и список диалогов.':'Сервер подтвердил команду остановки, но список ещё не подтверждает завершение. Обнови список и модели.';
    }catch{if(currentEpoch(e)&&current===c)error('Сервер подтвердил команду остановки, но список не подтверждён. Обнови список и модели.');}
   }else status.textContent='Сервер подтвердил команду остановки.';
  }
  catch{if(currentEpoch(e))error('Остановка не подтверждена. Следующий ответ автоматически не запускается.');}
  finally{if(currentEpoch(e)){controlBusy=false;if(!running)render();else renderControls();}}
 }
 async function controlRound(action,confirmed=false){
  if(!round||busy||running||controlBusy||round.interrupted)return;
  if(confirmed&&!confirm(action==='retry'?'Разрешить повтор ответа? Новый запуск может быть оплачен.':'Подтвердить пропуск неизвестного ответа без автоматического повтора?'))return;
  const e=epoch,c=current,snapshot=round;busy=true;render();
  try{const r=await api.control(snapshot,action,confirmed);if(currentEpoch(e)&&current===c&&scope(r,c)){round=r;status.textContent='Состояние изменено. Для следующего ответа нужна отдельная команда.';await refreshList(e);await refreshHistory(e);}}
  catch{if(currentEpoch(e))error('Изменение не подтверждено. Проверь состояние.');}finally{if(currentEpoch(e)){busy=false;render();}}
 }
 render();void load();
 return {close(){transport.close();root.remove();}};
}
