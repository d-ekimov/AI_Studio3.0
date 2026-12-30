import {createOwnWalletReadPreview,validSnapshot} from './docs/web-interop-preview/wallet-read-preview.mjs';
import {createProfileReadPreview} from './docs/web-interop-preview/profile-read-preview.mjs';
import {createWebCloudGalleryPreview} from './cloud-gallery-preview.mjs';
import {createCloudReadPreview} from './docs/web-interop-preview/cloud-read-preview.mjs';
import {createWebTextCatalogPreview} from './web-text-catalog-preview.mjs';
import {mountWebCloudGallery} from './cloud-gallery-preview-ui.mjs';
import {mountMobileCloudRead} from './mobile-cloud-read-ui.mjs';
import {mountWebTextCatalog} from './web-text-catalog-ui.mjs';
import {mountAccountCloudPreview} from './account-cloud-preview-ui.mjs';
import {createLegacyEnvelopeReader} from './docs/web-interop-preview/legacy-envelope-reader-v2.mjs?v=20261229-061';
import {mountLegacyEnvelopePreview} from './docs/web-interop-preview/legacy-envelope-ui-v2.mjs?v=20261229-061';
import {createWorkspaceIdentityPreviewV2} from './docs/web-interop-preview/workspace-identity-preview-v2.mjs?v=20261230-065';
import {mountWorkspaceIdentityPreviewV2} from './workspace-identity-ui-v2.mjs?v=20261230-065';
// Owner-pilot is a compile-time preview, not enabled by query string/local storage.
const WEB_OWNER_READ_ONLY_PILOT=false;
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
// Fixed single read-only RPC; bypass the SDK's additional session lock after verification.
export async function fetchOwnerWalletRead(client,binding,{fetcher=globalThis.fetch,signal}={}){
 try{
  const base=new URL(client.supabaseUrl),key=client.supabaseKey;
  if(base.protocol!=='https:'||!/^([a-z0-9]{1,64})[.]supabase[.]co$/.test(base.hostname)||base.port||base.username||base.password||base.pathname!=='/'||base.search||base.hash||typeof key!=='string'||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(key)||!UUID.test(binding?.id||'')||typeof binding?.token!=='string'||!binding.token)return {state:'unavailable'};
  const res=await fetcher(base.origin+'/rest/v1/rpc/ravdic_wallet_snapshot_v1',{method:'POST',headers:{apikey:key,authorization:'Bearer '+binding.token,'content-type':'application/json',accept:'application/json'},body:JSON.stringify({p_expected:binding.id,p_currency:'RUB'}),cache:'no-store',credentials:'omit',redirect:'error',signal});
  if(res.status===401||res.status===403)return {state:'denied'};
  if(!res.ok||!res.headers.get('content-type')?.toLowerCase().startsWith('application/json')||!res.body)return {state:'unavailable'};
  const declared=res.headers.get('content-length');if(declared!==null&&(!/^\d{1,8}$/.test(declared)||Number(declared)>65536))return {state:'invalid_response'};
  const reader=res.body.getReader(),chunks=[];let size=0;
  try{for(;;){const next=await reader.read();if(next.done)break;size+=next.value.byteLength;if(size>65536){await reader.cancel();return {state:'invalid_response'};}chunks.push(next.value);}}finally{reader.releaseLock();}
  const bytes=new Uint8Array(size);let offset=0;for(const part of chunks){bytes.set(part,offset);offset+=part.byteLength;}
  const data=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));return validSnapshot(data,'RUB')?{state:'ok',data}:{state:'invalid_response'};
 }catch{return {state:'unavailable'};}
}
export function createOwnerWebPilotGate(client,{enabled=false,walletFetch=globalThis.fetch}={}){
 let epoch=0,active=null,request=null;
 function invalidate(){epoch++;active=null;request?.abort();request=null;}
 async function session(){try{const r=await client.auth.getSession(),s=r?.data?.session;if(r?.error)return {state:'unavailable'};if(!s)return {state:'no_session'};const id=s.user?.id,token=s.access_token;if(!UUID.test(id||'')||typeof token!=='string'||!token)return {state:'denied'};return {state:'ok',id,token,epoch};}catch{return {state:'unavailable'};}}
 async function current(a){if(!a||a.epoch!==epoch)return false;const n=await session();return a.epoch===epoch&&n.state==='ok'&&n.id===a.id&&n.token===a.token;}
 async function authorize(stage=()=>{}){
  if(enabled!==true)return {state:'not_enabled'};
  invalidate();const mark=epoch;stage('session');const a=await session();if(a.state!=='ok')return {state:a.state};if(mark!==epoch)return {state:'account_changed'};
  try{
   stage('identity');const u=await client.auth.getUser(a.token);if(u?.error||u?.data?.user?.id!==a.id)return {state:'denied'};
   stage('mfa');const m=await client.auth.mfa.getAuthenticatorAssuranceLevel(a.token);if(m?.error||!['aal1','aal2'].includes(m?.data?.currentLevel))return {state:'unavailable'};
   if(m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2')return {state:'mfa_required'};
   stage('session');if(!(await current(a)))return {state:'account_changed'};
   // One authoritative server RPC: it binds the verified account, active session, MFA and pilot allowlist.
   // No repeated remote getUser/MFA loops, no client-side email/role guesses.
   stage('wallet');if(mark!==epoch)return {state:'account_changed'};const ctl=new AbortController();request=ctl;
   const result=await fetchOwnerWalletRead(client,a,{fetcher:walletFetch,signal:ctl.signal});if(request===ctl)request=null;
   stage('session');if(!(await current(a)))return {state:'account_changed'};
   if(result.state!=='ok')return {state:result.state};
   active=a;return {state:'ok'};
  }catch{return {state:'unavailable'};}
 }
 async function authorized(){const a=active;return a!==null&&await current(a)&&active===a;}
 return {authorize,authorized,invalidate};
}
export function mountOwnerWebPilot(root,client,{enabled=false,mode='studio',document:doc=globalThis.document,gateFactory=createOwnerWebPilotGate,viewFactory=defaultViews,timeoutMs=60000,legacyEnabled=false,stableWorkspaceEnabled=false}={}){
 if(!root||!client||enabled!==true||!['studio','account','both'].includes(mode))return null;
 const el=(tag,text)=>{const e=doc.createElement(tag);if(text!==undefined)e.textContent=text;return e;};
 let epoch=0,busy=false,closed=false,controllers=[],sub;
 const gate=gateFactory(client,{enabled:true}),heading=el('h2','Закрытый просмотр RAVDIC'),note=el('p',stableWorkspaceEnabled===true&&mode!=='account'?'Доступ только подтверждённому аккаунту пилота. Только отдельно разрешённые задачи можно изменить после подтверждения. Генерации, импорт, кошелёк и другие изменения выключены.':'Доступ только подтверждённому аккаунту пилота. Новые генерации, изменения, удаление и платежи здесь не запускаются.'),status=el('p','Нажмите для проверки доступа.'),panel=el('div'),open=el('button','Открыть закрытые функции');status.setAttribute('role','status');status.setAttribute('aria-live','polite');open.type='button';
 function clear(){epoch++;busy=false;gate.invalidate();for(const c of controllers)c?.close();controllers=[];panel.replaceChildren();panel.hidden=true;open.disabled=false;status.textContent='Данные очищены. Подтвердите доступ заново.';}
 async function start(){
  if(busy||closed)return;clear();const mark=epoch;busy=true;open.disabled=true;status.textContent='Проверяем доступ на сервере…';
  const steps={session:'сеанса',identity:'аккаунта',mfa:'двухэтапной защиты',wallet:'доступа к кошельку'};let last='сеанса',finished=false,timer;const progress=x=>{if(!finished&&mark===epoch&&steps[x]){last=steps[x];status.textContent='Проверка '+last+'… (до '+Math.ceil(timeoutMs/1000)+' сек.)';}};
  try{const r=await Promise.race([ (async()=>{const a=await gate.authorize(progress);if(a.state!=='ok')return a;return {state:(await gate.authorized())?'ok':'denied'};})(),new Promise(resolve=>{timer=setTimeout(()=>resolve({state:'timeout'}),timeoutMs);})]);finished=true;if(closed||mark!==epoch)return;
   if(r.state==='timeout'){gate.invalidate();status.textContent='Сервер не ответил при проверке '+last+'. Повторите проверку доступа.';return;}
   if(r.state==='no_session'){status.textContent='Вход не найден. Войдите в Google-аккаунт и вернитесь сюда.';return;}
   if(r.state==='mfa_required'){status.textContent='Подтвердите двухэтапную защиту на обычном сайте и вернитесь сюда.';return;}
   if(r.state==='account_changed'){status.textContent='Аккаунт или сеанс изменился. Повторите проверку доступа.';return;}
   if(r.state==='unavailable'||r.state==='invalid_response'){status.textContent='Не удалось проверить '+last+'. Повторите проверку доступа.';return;}
   if(r.state!=='ok'){status.textContent='Закрытый доступ не подтверждён.';return;}
   // Every view rechecks user/session and its own server authorization when explicitly loaded.
   controllers=viewFactory(mode,panel,client,doc,{legacyEnabled:legacyEnabled===true,...(stableWorkspaceEnabled===true&&mode!=='account'?{stableWorkspaceEnabled:true}:{})});panel.hidden=false;status.textContent=stableWorkspaceEnabled===true&&mode!=='account'?'Доступ подтверждён. Выберите раздел; закрытый тест задач требует отдельного согласия.':'Доступ подтверждён. Выберите раздел для просмотра.';
  }catch{if(mark===epoch){for(const c of controllers)c?.close();controllers=[];panel.replaceChildren();panel.hidden=true;status.textContent='Не удалось подтвердить доступ.';}}
  finally{finished=true;clearTimeout(timer);if(mark===epoch){busy=false;open.disabled=false;}}
 }
 open.addEventListener('click',start);root.hidden=false;panel.hidden=true;root.replaceChildren(heading,note,open,status,panel);
 if(typeof client.auth?.onAuthStateChange==='function')sub=client.auth.onAuthStateChange(clear)?.data?.subscription;
 const visibility=()=>{if(doc.hidden)clear();};doc.addEventListener?.('visibilitychange',visibility);
 return {clear,close(){if(closed)return;clear();closed=true;sub?.unsubscribe();doc.removeEventListener?.('visibilitychange',visibility);root.hidden=true;}};
}
export function mountOwnerLegacyHistory(root,client,{enabled=false,document:doc=globalThis.document,readerFactory=createLegacyEnvelopeReader,mount=mountLegacyEnvelopePreview}={}){
 if(!root||!client||enabled!==true)return null;
 const api=readerFactory(client,{enabled:true});try{const controller=mount(root,api,{enabled:true,auth:client.auth,document:doc});if(!controller)api?.close();return controller;}catch(e){api?.close();throw e;}
}
export function mountOwnerStableWorkspace(root,client,{enabled=false,document:doc=globalThis.document,apiFactory=createWorkspaceIdentityPreviewV2,mount=mountWorkspaceIdentityPreviewV2}={}){
 if(!root||!client||enabled!==true)return null;
 const api=apiFactory(client,{enabled:true});try{const controller=mount(root,api,{enabled:true,auth:client.auth,document:doc});if(!controller)api?.close();return controller;}catch(e){api?.close();throw e;}
}
function defaultViews(mode,panel,client,doc,{legacyEnabled=false,stableWorkspaceEnabled=false}={}){
 const child=()=>{const e=doc.createElement('section');e.className='settings-card';panel.append(e);return e;};
 if(mode==='account')return [mountAccountCloudPreview(child(),{enabled:true,auth:client.auth,document:doc,profile:createProfileReadPreview(client,{enabled:true}),wallet:createOwnWalletReadPreview(client,{enabled:true})})];
 const mounted=[];try{
  if(mode==='both')mounted.push(mountAccountCloudPreview(child(),{enabled:true,auth:client.auth,document:doc,profile:createProfileReadPreview(client,{enabled:true}),wallet:createOwnWalletReadPreview(client,{enabled:true})}));
  mounted.push(mountWebTextCatalog(child(),createWebTextCatalogPreview(client,{enabled:true}),{enabled:true,auth:client.auth,document:doc}));
  mounted.push(mountMobileCloudRead(child(),createCloudReadPreview(client,{enabled:true,editEnabled:false}),{enabled:true,editEnabled:false,auth:client.auth,document:doc}));
  if(stableWorkspaceEnabled===true)mounted.push(mountOwnerStableWorkspace(child(),client,{enabled:true,document:doc}));
  mounted.push(mountWebCloudGallery(child(),createWebCloudGalleryPreview(client,{enabled:true,writeEnabled:false,baseUrl:client.supabaseUrl,publishableKey:client.supabaseKey}),{enabled:true,writeEnabled:false,auth:client.auth,document:doc}));
  if(legacyEnabled===true)mounted.push(mountOwnerLegacyHistory(child(),client,{enabled:true,document:doc}));return mounted;}catch(e){for(const x of mounted)x?.close();throw e;}
}
if(typeof window!=='undefined'&&WEB_OWNER_READ_ONLY_PILOT){
 const boot=()=>{const client=window.aiStudioSupabase,root=document.querySelector('#ownerWebPilotPreview');if(!client||!root)return false;
  const mode=root.dataset.mode==='account'?'account':'studio',ctl=mountOwnerWebPilot(root,client,{enabled:true,mode});window.addEventListener('pagehide',()=>ctl?.clear());return true;};
 if(!boot())window.addEventListener('aiStudioSupabaseReady',boot,{once:true});
}
