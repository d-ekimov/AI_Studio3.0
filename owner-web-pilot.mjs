import {createOwnWalletReadPreview} from './docs/web-interop-preview/wallet-read-preview.mjs';
import {createProfileReadPreview} from './docs/web-interop-preview/profile-read-preview.mjs';
import {createWebCloudGalleryPreview} from './cloud-gallery-preview.mjs';
import {createCloudReadPreview} from './docs/web-interop-preview/cloud-read-preview.mjs';
import {createWebTextCatalogPreview} from './web-text-catalog-preview.mjs';
import {mountWebCloudGallery} from './cloud-gallery-preview-ui.mjs';
import {mountMobileCloudRead} from './mobile-cloud-read-ui.mjs';
import {mountWebTextCatalog} from './web-text-catalog-ui.mjs';
import {mountAccountCloudPreview} from './account-cloud-preview-ui.mjs';
// Owner-pilot is a compile-time preview, not enabled by query string/local storage.
const WEB_OWNER_READ_ONLY_PILOT=false;
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function createOwnerWebPilotGate(client,{enabled=false,walletFactory=createOwnWalletReadPreview}={}){
 let epoch=0,active=null;
 const wallet=walletFactory(client,{enabled});
 function invalidate(){epoch++;active=null;wallet.invalidate();}
 async function bind(){
  try{const s=await client.auth.getSession(),session=s?.data?.session,token=session?.access_token;
   if(s?.error||!UUID.test(session?.user?.id||'')||typeof token!=='string'||!token)return null;
   const u=await client.auth.getUser(),m=await client.auth.mfa.getAuthenticatorAssuranceLevel(),id=u?.data?.user?.id;
   if(u?.error||m?.error||!UUID.test(id||'')||session.user.id!==id||!['aal1','aal2'].includes(m?.data?.currentLevel)||(m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2'))return null;
   return {id,token,epoch};
  }catch{return null;}
 }
 async function current(a){if(!a||a.epoch!==epoch)return false;const n=await bind();return a.epoch===epoch&&n?.id===a.id&&n?.token===a.token;}
 async function authorize(){
  if(enabled!==true)return {state:'not_enabled'};
  invalidate();const mark=epoch,a=await bind();if(!a||mark!==epoch)return {state:'denied'};
  try{if(!(await current(a)))return {state:'account_changed'};
   const result=await wallet.snapshot('RUB');if(!(await current(a)))return {state:'account_changed'};
   // Wallet snapshot is an existing server-side owner-pilot gate; no email/client role guesses.
   if(result.state!=='ok'||result.readOnly!==true||!['ready','not_created','reconciliation_required'].includes(result.data?.state)||result.data.commercialEnabled!==false)return {state:'denied'};
   active=a;return {state:'ok'};
  }catch{return {state:'unavailable'};}
 }
 async function authorized(){const a=active;return a!==null&&await current(a)&&active===a;}
 return {authorize,authorized,invalidate};
}
export function mountOwnerWebPilot(root,client,{enabled=false,mode='studio',document:doc=globalThis.document,gateFactory=createOwnerWebPilotGate,viewFactory=defaultViews,timeoutMs=15000}={}){
 if(!root||!client||enabled!==true||!['studio','account','both'].includes(mode))return null;
 const el=(tag,text)=>{const e=doc.createElement(tag);if(text!==undefined)e.textContent=text;return e;};
 let epoch=0,busy=false,closed=false,controllers=[],sub;
 const gate=gateFactory(client,{enabled:true}),heading=el('h2','Закрытый просмотр RAVDIC'),note=el('p','Доступ только подтверждённому аккаунту пилота. Новые генерации, изменения, удаление и платежи здесь не запускаются.'),status=el('p','Нажмите для проверки доступа.'),panel=el('div'),open=el('button','Открыть закрытые функции');status.setAttribute('role','status');status.setAttribute('aria-live','polite');open.type='button';
 function clear(){epoch++;busy=false;gate.invalidate();for(const c of controllers)c?.close();controllers=[];panel.replaceChildren();panel.hidden=true;open.disabled=false;status.textContent='Данные очищены. Подтвердите доступ заново.';}
 async function start(){
  if(busy||closed)return;clear();const mark=epoch;busy=true;open.disabled=true;status.textContent='Проверяем доступ на сервере…';
  let timer;try{const r=await Promise.race([ (async()=>{const a=await gate.authorize();if(a.state!=='ok')return a;return {state:(await gate.authorized())?'ok':'denied'};})(),new Promise(resolve=>{timer=setTimeout(()=>resolve({state:'timeout'}),timeoutMs);})]);if(closed||mark!==epoch)return;
   if(r.state==='timeout'){gate.invalidate();status.textContent='Сервер не ответил. Повторите проверку доступа.';return;}
   if(r.state!=='ok'){status.textContent='Закрытый доступ не подтверждён.';return;}
   // Every view rechecks user/session and its own server authorization when explicitly loaded.
   controllers=viewFactory(mode,panel,client,doc);panel.hidden=false;status.textContent='Доступ подтверждён. Выберите раздел для просмотра.';
  }catch{if(mark===epoch){for(const c of controllers)c?.close();controllers=[];panel.replaceChildren();panel.hidden=true;status.textContent='Не удалось подтвердить доступ.';}}
  finally{clearTimeout(timer);if(mark===epoch){busy=false;open.disabled=false;}}
 }
 open.addEventListener('click',start);root.hidden=false;panel.hidden=true;root.replaceChildren(heading,note,open,status,panel);
 if(typeof client.auth?.onAuthStateChange==='function')sub=client.auth.onAuthStateChange(clear)?.data?.subscription;
 const visibility=()=>{if(doc.hidden)clear();};doc.addEventListener?.('visibilitychange',visibility);
 return {clear,close(){if(closed)return;clear();closed=true;sub?.unsubscribe();doc.removeEventListener?.('visibilitychange',visibility);root.hidden=true;}};
}
function defaultViews(mode,panel,client,doc){
 const child=()=>{const e=doc.createElement('section');e.className='settings-card';panel.append(e);return e;};
 if(mode==='account')return [mountAccountCloudPreview(child(),{enabled:true,auth:client.auth,document:doc,profile:createProfileReadPreview(client,{enabled:true}),wallet:createOwnWalletReadPreview(client,{enabled:true})})];
 const mounted=[];try{
  if(mode==='both')mounted.push(mountAccountCloudPreview(child(),{enabled:true,auth:client.auth,document:doc,profile:createProfileReadPreview(client,{enabled:true}),wallet:createOwnWalletReadPreview(client,{enabled:true})}));
  mounted.push(mountWebTextCatalog(child(),createWebTextCatalogPreview(client,{enabled:true}),{enabled:true,auth:client.auth,document:doc}));
  mounted.push(mountMobileCloudRead(child(),createCloudReadPreview(client,{enabled:true,editEnabled:false}),{enabled:true,editEnabled:false,auth:client.auth,document:doc}));
  mounted.push(mountWebCloudGallery(child(),createWebCloudGalleryPreview(client,{enabled:true,writeEnabled:false,baseUrl:client.supabaseUrl,publishableKey:client.supabaseKey}),{enabled:true,writeEnabled:false,auth:client.auth,document:doc}));return mounted;}catch(e){for(const x of mounted)x?.close();throw e;}
}
if(typeof window!=='undefined'&&WEB_OWNER_READ_ONLY_PILOT){
 const boot=()=>{const client=window.aiStudioSupabase,root=document.querySelector('#ownerWebPilotPreview');if(!client||!root)return false;
  const mode=root.dataset.mode==='account'?'account':'studio',ctl=mountOwnerWebPilot(root,client,{enabled:true,mode});window.addEventListener('pagehide',()=>ctl?.clear());return true;};
 if(!boot())window.addEventListener('aiStudioSupabaseReady',boot,{once:true});
}
