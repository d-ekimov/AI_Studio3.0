import {createWebCloudGalleryPreview} from './cloud-gallery-preview.mjs';
// This is a build-time preview switch, never enabled by query strings or localStorage.
const CLOUD_GALLERY_WEB_PREVIEW=false;
const labels={image:'Изображение',video:'Видео',audio:'Аудио'};
const messages={not_enabled:'Облачная галерея пока выключена.',denied:'Доступ к облачной галерее не подтверждён.',account_changed:'Аккаунт изменился. Обновите список.',invalid_response:'Ответ сервера не подтверждён.',unknown:'Операция не подтверждена. Не повторяйте автоматически.',unavailable:'Облачная галерея временно недоступна.'};
function make(doc,tag,text,cls){const e=doc.createElement(tag);if(text!==undefined)e.textContent=text;if(cls)e.className=cls;return e;}
export function mountWebCloudGallery(root,api,{enabled=false,writeEnabled=true,auth=null,document:doc=globalThis.document,confirmDelete=txt=>globalThis.confirm(txt)}={}){
 if(!root||enabled!==true||!api)return null;
 root.hidden=false;let epoch=0,busy=false,rows=[],next=null,sources=[],sourceNext=null,view=null,closed=false,subscription,filter='all';
 const header=make(doc,'h2','Личная облачная галерея'),note=make(doc,'p',writeEnabled===true?'Просматривайте и удаляйте личные облачные копии. Сохранение готового результата не запускает новую генерацию.':'Личные облачные копии, только просмотр. Сохранение и удаление выключены.');
 const status=make(doc,'p','Нажмите «Обновить галерею».','connect-state');status.setAttribute('role','status');status.setAttribute('aria-live','polite');
 const tools=make(doc,'div',undefined,'workflow-actions'),gallery=make(doc,'div',undefined,'gallery-private-list'),eligible=make(doc,'div',undefined,'gallery-private-list'),preview=make(doc,'div',undefined,'media-result');
 function button(text,handler){const b=make(doc,'button',text,'outline-btn');b.type='button';b.addEventListener('click',handler);return b;}
 const refresh=button('Обновить галерею',()=>load(false)),more=button('Показать ещё',()=>load(true)),existing=button('Готовые задачи',()=>loadExisting(false)),sourceMore=button('Следующие задачи',()=>loadExisting(true));
 const controls=writeEnabled===true?[refresh,more,existing,sourceMore]:[refresh,more];tools.append(...controls);const filters=make(doc,'div',undefined,'workflow-actions');for(const [k,v] of [['all','Все'],['image','Изображения'],['video','Видео'],['audio','Аудио']])filters.append(button(v,()=>{filter=k;dismiss();render();renderSources();}));
 function dismiss(){view?.release();view=null;preview.replaceChildren();}
 function message(code){status.textContent=messages[code]||'Операция не подтверждена. Обновите список, не повторяйте автоматически.';}
 function showButtons(){for(const b of controls)b.disabled=busy;more.hidden=next===null;sourceMore.hidden=sourceNext===null;}
 function clear(){epoch++;api.invalidate();dismiss();rows=[];next=null;sources=[];sourceNext=null;busy=false;gallery.replaceChildren();eligible.replaceChildren();status.textContent='Список очищен. Обновите галерею.';showButtons();}
 function begin(){if(busy||closed)return null;busy=true;showButtons();status.textContent='Проверяем…';return epoch;}
 function active(rev){return !closed&&rev===epoch;}
 function end(rev){if(active(rev)){busy=false;showButtons();render();renderSources();}}
 function rowText(x){return (labels[x.kind]||'Файл')+' · '+x.model;}
 function render(){
  gallery.replaceChildren();
  for(const x of rows.filter(x=>filter==='all'||x.kind===filter)){
   const card=make(doc,'article',undefined,'media-model-card'), title=make(doc,'strong',rowText(x)), info=make(doc,'small',new Date(x.createdAt).toLocaleString('ru-RU')+' · '+x.bytes+' байт');
   const open=button('Открыть',()=>openItem(x)),remove=button('Удалить облачную копию',()=>removeItem(x));
   open.disabled=remove.disabled=busy;card.append(title,info,open);if(writeEnabled===true)card.append(remove);gallery.append(card);
  }
 }
 function renderSources(){
  eligible.replaceChildren();
  if(sources.length)eligible.append(make(doc,'h3','Готовые результаты для сохранения'));
  for(const x of sources.filter(x=>filter==='all'||x.kind===filter)){const row=make(doc,'article',undefined,'media-model-card'),label=make(doc,'strong',rowText(x)+' · результат '+(x.index+1)),save=button(x.state==='deleting'?'Завершить удаление':x.state&&x.state!=='eligible'?'Проверить копию':'Сохранить копию',()=>x.state==='deleting'?removeItem(x):saveItem(x));save.disabled=busy;row.append(label,save);if(x.state&&x.state!=='eligible')row.append(make(doc,'small',x.state==='deleting'?'Удаление ожидает подтверждения':'Сохранение ожидает подтверждения'));eligible.append(row);}
 }
 async function load(morePage){
  if(morePage&&next===null)return;const rev=begin();if(rev===null)return;if(!morePage){dismiss();rows=[];next=null;render();}
  try{const r=await api.list({before:morePage?next:null});if(!active(rev))return;if(r.state!=='ok'){message(r.state);return;}
   const ids=new Set(rows.map(x=>x.taskId+':'+x.index));if(r.rows.some(x=>{const k=x.taskId+':'+x.index;if(ids.has(k))return true;ids.add(k);return false;})){message('invalid_response');return;}
   rows.push(...r.rows);next=r.next;status.textContent=rows.length?'Галерея обновлена.':'Облачных файлов пока нет.';
  }catch{if(active(rev))message('unknown');}finally{end(rev);}
 }
 async function loadExisting(morePage){
  if(writeEnabled!==true)return;
  if(morePage&&sourceNext===null)return;const rev=begin();if(rev===null)return;if(!morePage){sources=[];sourceNext=null;renderSources();}
  try{const r=await api.existing({before:morePage?sourceNext:null});if(!active(rev))return;if(r.state!=='ok'){message(r.state);return;}
   const ids=new Set(sources.map(x=>x.taskId+':'+x.index));if(r.items.some(x=>{const k=x.taskId+':'+x.index;if(ids.has(k))return true;ids.add(k);return false;})){message('invalid_response');return;}
   sources.push(...r.items);sourceNext=r.next;status.textContent=sources.length?'Выберите готовый результат.':'Готовых результатов на этой странице нет.';
  }catch{if(active(rev))message('unknown');}finally{end(rev);}
 }
 async function openItem(x){const rev=begin();if(rev===null)return;dismiss();
  try{const r=await api.open(x);if(!active(rev)){r.release?.();return;}if(r.state!=='ok'){message(r.state);return;}
   if(typeof r.objectUrl!=='string'||!r.objectUrl.startsWith('blob:')){r.release?.();message('invalid_response');return;}
   view=r;const media=make(doc,x.kind==='image'?'img':x.kind);media.src=r.objectUrl;
   if(x.kind==='image')media.alt='Личная облачная копия';else{media.controls=true;media.preload='none';}
   const save=make(doc,'a','Скачать','outline-btn');save.href=r.objectUrl;save.download='ravdic-'+x.taskId+'-'+x.index+'.'+({image:x.mime==='image/jpeg'?'jpg':x.mime==='image/webp'?'webp':'png',video:'mp4',audio:'mp3'}[x.kind]);save.rel='noopener';preview.append(media,save,button('Закрыть просмотр',dismiss));status.textContent='Файл открыт.';
  }catch{if(active(rev))message('unknown');}finally{end(rev);}
 }
 async function saveItem(x){if(writeEnabled!==true)return;const rev=begin();if(rev===null)return;
  try{const r=await api.materialize(x.taskId,x.index);if(!active(rev))return;
   if(['ready','identical_ready'].includes(r.state))status.textContent='Копия сохранена. Обновите галерею.';else if(r.state==='not_claimed')status.textContent='Результат уже обработан. Проверьте галерею.';else message(r.state);
  }catch{if(active(rev))message('unknown');}finally{end(rev);}
 }
 async function removeItem(x){
  if(writeEnabled!==true)return;
  if(busy||closed)return;const requested=epoch;if(!confirmDelete('Удалить личную облачную копию? История генерации и оплаты не изменится.')||requested!==epoch)return;const rev=begin();if(rev===null)return;dismiss();
  try{const r=await api.remove(x.taskId,x.index,true);if(!active(rev))return;if(r.state==='deleted'){rows=rows.filter(y=>y.taskId!==x.taskId||y.index!==x.index);sources=sources.filter(y=>y.taskId!==x.taskId||y.index!==x.index);next=null;sourceNext=null;status.textContent='Облачная копия удалена. Обновите список.';}else message(r.state);
  }catch{if(active(rev))message('unknown');}finally{end(rev);}
 }
 root.replaceChildren(header,note,tools,filters,status,preview,gallery,eligible);showButtons();
 if(typeof auth?.onAuthStateChange==='function')subscription=auth.onAuthStateChange(clear)?.data?.subscription;
 const visibility=()=>{if(doc.hidden)clear();};doc.addEventListener?.('visibilitychange',visibility);
 function close(){if(closed)return;clear();closed=true;subscription?.unsubscribe();api.close();doc.removeEventListener?.('visibilitychange',visibility);root.hidden=true;}
 return {clear,close};
}
if(typeof window!=='undefined'&&CLOUD_GALLERY_WEB_PREVIEW){
 const client=window.aiStudioSupabase,root=document.querySelector('#cloudGalleryPreview');
 if(client&&root){
  const api=createWebCloudGalleryPreview(client,{enabled:true,baseUrl:client.supabaseUrl,publishableKey:client.supabaseKey});
  const controller=mountWebCloudGallery(root,api,{enabled:true,auth:client.auth});window.addEventListener('pagehide',()=>controller?.clear());
 }
}
