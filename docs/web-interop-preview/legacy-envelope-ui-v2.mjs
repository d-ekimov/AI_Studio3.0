// Optional closed read-only view; never mounts or calls a server without an explicit enable.
export function mountLegacyEnvelopePreview(root,api,{enabled=false,auth,document:doc=globalThis.document}={}){
 if(!root||!api||enabled!==true)return null;
 const el=(tag,txt)=>{const x=doc.createElement(tag);if(txt!==undefined)x.textContent=txt;return x;};
 const button=(text,fn)=>{const b=el('button',text);b.type='button';b.addEventListener('click',fn);return b;};
 const title=el('h2','Старые переписки (только просмотр)'),note=el('p','Откройте список. Ничего не импортируется, не удаляется и не отправляется моделям.');
 const status=el('p','Нажмите для загрузки.');status.setAttribute('role','status');status.setAttribute('aria-live','polite');
 const list=el('section'),detail=el('section'),rows=new Map();let cursor=null,epoch=0,busy=false,closed=false,sub;
 const load=button('Загрузить историю сайта',()=>page(false)),more=button('Следующая страница',()=>page(true));more.hidden=true;
 function buttons(){load.disabled=busy;more.disabled=busy;more.hidden=cursor===null;}
 function valid(mark){return !closed&&mark===epoch;}
 function clear(){epoch++;busy=false;cursor=null;rows.clear();list.replaceChildren();detail.replaceChildren();api.invalidate();status.textContent='Данные очищены. Загрузите историю заново.';buttons();}
 function failure(r){status.textContent=r?.state==='timeout'?'Сервер не ответил. Повторите загрузку.':r?.state==='account_changed'?'Аккаунт изменился. Загрузите заново.':r?.state==='reference_conflict'?'Переписка содержит неподтверждённые ссылки. Она не была загружена.':r?.state==='restore_limit'?'Переписка слишком велика для этого просмотра.':r?.state==='unsupported_content'?'Нет сообщений или формат переписки пока не поддерживается.':r?.state==='invalid_response'?'Ответ истории не прошёл проверку формата.':r?.state==='denied'?'Доступ к переписке не подтверждён.':'Не удалось загрузить историю. Повторите попытку.';}
 function renderList(){list.replaceChildren();list.append(el('h3','Список переписок'));if(!rows.size)list.append(el('p','Переписок нет.'));for(const x of rows.values()){const item=el('div');item.append(el('p',x.title),el('p',x.model+' · '+x.created_at),button('Открыть '+x.title,()=>open(x.id)));list.append(item);}}
 async function page(append){if(closed||busy||append&&cursor===null)return;if(!append){clear();}const mark=epoch,next=append?cursor:null;busy=true;buttons();status.textContent='Загружаем историю…';
  try{const r=await api.list(next);if(!valid(mark))return;if(r?.state!=='ok'||!Array.isArray(r.data?.rows)){failure(r);return;}
   for(const x of r.data.rows){if(rows.has(x.id)){status.textContent='Повтор записи не подтверждён. Обновите список.';rows.clear();cursor=null;list.replaceChildren();return;}}
   for(const x of r.data.rows)rows.set(x.id,x);cursor=r.data.next_after;renderList();status.textContent='История загружена.';
  }catch{if(valid(mark))failure();}finally{if(valid(mark)){busy=false;buttons();}}}
 async function open(id){if(closed||busy||!rows.has(id))return;const mark=epoch;busy=true;buttons();detail.replaceChildren();status.textContent='Загружаем переписку…';
  try{const r=await api.read(id);if(!valid(mark))return;if(r?.state!=='ok'||r.data?.chat?.id!==id||!Array.isArray(r.data?.messages)){failure(r);return;}
   const x=r.data;detail.append(el('h3',x.chat.title),el('p',x.chat.model));
   for(const m of x.messages){const box=el('article');box.append(el('p',(m.role==='user'?'Пользователь':'ИИ')+' · '+m.created_at),el('p',m.content));
    for(const a of m.attachments)box.append(el('p','Вложение: '+a.name+' ('+a.size+' байт)'));
    for(const c of m.citations)box.append(el('p','Источник '+c.label+': '+c.url));
    detail.append(box);}
   status.textContent='Переписка загружена. Вложения и ссылки показаны без скачивания.';
  }catch{if(valid(mark))failure();}finally{if(valid(mark)){busy=false;buttons();}}}
 root.hidden=false;root.replaceChildren(title,note,load,more,status,list,detail);buttons();
 if(typeof auth?.onAuthStateChange==='function')sub=auth.onAuthStateChange(clear)?.data?.subscription;
 const visibility=()=>{if(doc.hidden)clear();};doc.addEventListener?.('visibilitychange',visibility);
 return {clear,close(){if(closed)return;clear();closed=true;sub?.unsubscribe();doc.removeEventListener?.('visibilitychange',visibility);api.close?.();root.hidden=true;}};
}
