import {createOwnWalletReadPreview,formatMinor} from './docs/web-interop-preview/wallet-read-preview.mjs';
import {createProfileReadPreview} from './docs/web-interop-preview/profile-read-preview.mjs';
const ACCOUNT_CLOUD_WEB_PREVIEW=false;
const messages={not_enabled:'Функция пока выключена.',denied:'Нужен подтверждённый вход и доступ.',account_changed:'Аккаунт изменился. Обновите данные.',invalid_response:'Ответ сервера не подтверждён.',unavailable:'Временно недоступно.',missing:'Профиль ещё не создан.'};
const op={deposit:'Пополнение',charge:'Списание',refund:'Возврат',adjustment:'Корректировка',chargeback:'Возврат платежа',deposit_refund:'Возврат пополнения',debt_repayment:'Погашение долга'};
const ps={pending:'Ожидается',processing:'Обрабатывается',succeeded:'Успешно',failed:'Не удалось',cancelled:'Отменён',partially_refunded:'Частичный возврат',refunded:'Возвращён',chargeback:'Возврат платежа'};
export function mountAccountCloudPreview(root,{profile,wallet,enabled=false,auth,document:doc=globalThis.document}={}){
 if(!root||enabled!==true||!profile||!wallet)return null;
 let epoch=0,closed=false,busy=false,minor=null,ledgerNext=null,payNext=null,ledgerIds=new Set(),payIds=new Set(),sub;
 const el=(tag,text)=>{const e=doc.createElement(tag);if(text!==undefined)e.textContent=text;return e;};
 const title=el('h2','Облачный аккаунт RAVDIC'),note=el('p','Личный профиль, сеансы и единый кошелёк. Только просмотр, без списаний или изменения профиля.'),status=el('p','Нажмите нужную кнопку.');status.setAttribute('role','status');status.setAttribute('aria-live','polite');
 const p=el('div'),w=el('div'),sessions=el('div'),ledger=el('div'),payments=el('div');
 function button(label,fn){const b=el('button',label);b.type='button';b.addEventListener('click',fn);return b;}
 const a=button('Обновить облачный профиль',()=>readProfile()),b=button('Показать сеансы',()=>readSessions()),c=button('Посмотреть кошелёк',()=>readWallet()),d=button('История операций',()=>readHistory('ledger',false)),e=button('История платежей',()=>readHistory('payments',false)),f=button('Ещё операции',()=>readHistory('ledger',true)),g=button('Ещё платежи',()=>readHistory('payments',true));
 const buttons=[a,b,c,d,e,f,g];const controls=el('div');controls.append(...buttons);
 function updateButtons(){for(const x of buttons)x.disabled=busy;d.disabled=e.disabled=busy||minor===null;f.hidden=ledgerNext===null;g.hidden=payNext===null;f.disabled=g.disabled=busy||minor===null;}
 function clear(){epoch++;profile.invalidate();wallet.invalidate();busy=false;minor=null;ledgerNext=payNext=null;ledgerIds=new Set();payIds=new Set();for(const x of [p,w,sessions,ledger,payments])x.replaceChildren();status.textContent='Данные очищены. Обновите после входа.';updateButtons();}
 function start(container){if(closed||busy)return null;busy=true;status.textContent='Проверяем текущий аккаунт…';container?.replaceChildren();updateButtons();return epoch;}
 function valid(rev){return !closed&&rev===epoch;}
 function finish(rev){if(valid(rev)){busy=false;updateButtons();}}
 function error(r){status.textContent=messages[r?.state]||'Не удалось подтвердить данные.';}
 function line(root,label,value){root.append(el('p',label+': '+(value??'—')));}
 async function readProfile(){const rev=start(p);if(rev===null)return;try{const r=await profile.readProfile();if(!valid(rev))return;if(r.state!=='ok'){error(r);return;}const x=r.profile;
  p.append(el('h3','Облачный профиль'));line(p,'Имя',x.displayName);line(p,'Имя пользователя',x.username);line(p,'О себе',x.bio);line(p,'Язык',x.language);line(p,'Часовой пояс',x.timezone);status.textContent='Профиль получен с сервера.';
 }catch{if(valid(rev))error();}finally{finish(rev);}}
 async function readSessions(){const rev=start(sessions);if(rev===null)return;try{const r=await profile.sessions();if(!valid(rev))return;if(r.state!=='ok'){error(r);return;}sessions.append(el('h3','Активные сеансы'));line(sessions,'Всего',r.total);for(const x of r.rows){line(sessions,x.is_current?'Текущий сеанс':'Другой сеанс',x.updated_at??x.created_at??'дата недоступна');}status.textContent='Сеансы получены. Устройства не идентифицируются по догадке.';
 }catch{if(valid(rev))error();}finally{finish(rev);}}
 async function readWallet(){const rev=start(w);if(rev===null)return;minor=null;ledgerNext=payNext=null;ledgerIds.clear();payIds.clear();ledger.replaceChildren();payments.replaceChildren();updateButtons();try{const r=await wallet.snapshot('RUB');if(!valid(rev))return;if(r.state!=='ok'){error(r);return;}const x=r.data;w.append(el('h3','Единый кошелёк · RUB'));
  if(x.state==='not_created'){line(w,'Состояние','Кошелёк ещё не создан');status.textContent='Баланс не создан, ноль не предполагается.';return;}
  if(x.state==='reconciliation_required'){line(w,'Состояние','Нужно сверить операции');status.textContent='Доступная сумма не подтверждена.';return;}
  minor=x.minorUnits;for(const [label,field] of [['Баланс','balanceMinor'],['Зарезервировано','reservedMinor'],['Доступно','availableMinor']])line(w,label,formatMinor(x[field],minor)+' ₽');for(const fund of x.funds)line(w,fund.fundType==='cash'?'Деньги':'Бонусы',formatMinor(fund.availableMinor,minor)+' ₽');line(w,'Оплата','Выключена');status.textContent='Суммы получены без изменения кошелька.';
 }catch{if(valid(rev))error();}finally{finish(rev);}}
 async function readHistory(kind,more){if(minor===null||busy)return;const container=kind==='ledger'?ledger:payments,ids=kind==='ledger'?ledgerIds:payIds,cursor=kind==='ledger'?ledgerNext:payNext;if(more&&cursor===null)return;
  let rev=start(more?null:container);if(rev===null)return;if(!more){ids.clear();if(kind==='ledger')ledgerNext=null;else payNext=null;}
  try{const r=await wallet.history({currency:'RUB',kind,limit:20,maxPages:1,cursor:more?cursor:null});if(!valid(rev))return;if(r.state!=='ok'){error(r);return;}
   if(r.rows.some(x=>{if(ids.has(x.id))return true;ids.add(x.id);return false;})){error({state:'invalid_response'});return;}
   if(!more)container.append(el('h3',kind==='ledger'?'Операции':'Платежи'));
   for(const x of r.rows){const label=kind==='ledger'?(op[x.operation]||'Операция'):(ps[x.status]||'Платёж');line(container,label,formatMinor(x.amountMinor,minor)+' ₽ · '+x.createdAt);}
   if(kind==='ledger')ledgerNext=r.next;else payNext=r.next;status.textContent=r.rows.length?'История обновлена.':'Записей на этой странице нет.';
  }catch{if(valid(rev))error();}finally{finish(rev);}}
 root.hidden=false;root.replaceChildren(title,note,controls,status,p,sessions,w,ledger,payments);updateButtons();
 if(typeof auth?.onAuthStateChange==='function')sub=auth.onAuthStateChange(clear)?.data?.subscription;
 const visibility=()=>{if(doc.hidden)clear();};doc.addEventListener?.('visibilitychange',visibility);
 return {clear,close(){clear();closed=true;sub?.unsubscribe();doc.removeEventListener?.('visibilitychange',visibility);root.hidden=true;}};
}
if(typeof window!=='undefined'&&ACCOUNT_CLOUD_WEB_PREVIEW){
 const boot=()=>{const client=window.aiStudioSupabase,root=document.querySelector('#accountCloudPreview');if(!client||!root)return false;
 const controller=mountAccountCloudPreview(root,{enabled:true,auth:client.auth,profile:createProfileReadPreview(client,{enabled:true}),wallet:createOwnWalletReadPreview(client,{enabled:true})});window.addEventListener('pagehide',()=>controller?.clear());return true;};
 if(!boot())window.addEventListener('aiStudioSupabaseReady',boot,{once:true});
}
