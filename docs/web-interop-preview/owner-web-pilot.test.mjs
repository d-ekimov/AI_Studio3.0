import test from 'node:test';
import assert from 'node:assert/strict';
import {createOwnerWebPilotGate,mountOwnerWebPilot} from '../../owner-web-pilot.mjs';
import {createWebCloudGalleryPreview} from '../../cloud-gallery-preview.mjs';
import {mountWebCloudGallery} from '../../cloud-gallery-preview-ui.mjs';
const owner='10000000-0000-4000-8000-000000000001',other='10000000-0000-4000-8000-000000000002';
const missing={state:'not_created',currency:'RUB',minorUnits:2,balanceMinor:null,reservedMinor:null,availableMinor:null,funds:[],spendingRestricted:null,depositsRestricted:null,currencyEnabled:false,commercialEnabled:false};
function fixture(){
 const f={id:owner,token:'fixture',calls:[],allowed:true,supabaseUrl:'https://fixture.supabase.co',supabaseKey:'sb_publishable_fixture'};let cb;
 f.auth={getUser:async()=>({data:{user:{id:f.id}}}),getSession:async()=>({data:{session:{user:{id:f.id},access_token:f.token}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1',nextLevel:'aal1'}})},onAuthStateChange:x=>{cb=x;return {data:{subscription:{unsubscribe(){cb=null;}}}};}};
 f.rpc=async(name,args)=>{f.calls.push([name,args]);return f.allowed?{data:missing}:{error:{code:'42501'}};};f.walletFetch=async(url,init)=>{assert.equal(url,'https://fixture.supabase.co/rest/v1/rpc/ravdic_wallet_snapshot_v1');assert.equal(init.headers.authorization,'Bearer '+f.token);assert.equal(init.headers.apikey,f.supabaseKey);assert.equal(init.redirect,'error');const args=JSON.parse(init.body);f.calls.push(['ravdic_wallet_snapshot_v1',args]);return new Response(f.allowed?JSON.stringify(missing):'{}',{status:f.allowed?200:403,headers:{'content-type':'application/json'}});};f.change=()=>{f.id=other;f.token='changed';cb?.();};return f;
}
class El{constructor(tag){this.tag=tag;this.children=[];this.listeners={};this.textContent='';this.hidden=false;}append(...x){this.children.push(...x);}replaceChildren(...x){this.children=x;}setAttribute(){}addEventListener(n,f){this.listeners[n]=f;}click(){return this.listeners.click?.();}}
const doc={createElement:t=>new El(t),addEventListener(){},removeEventListener(){}};
const find=(n,t)=>n.textContent===t?n:n.children.map(x=>find(x,t)).find(Boolean);
test('default off and foreign/denied account never opens any client features',async()=>{
 const f=fixture(),off=createOwnerWebPilotGate(f);assert.equal((await off.authorize()).state,'not_enabled');assert.equal(f.calls.length,0);f.allowed=false;
 const gate=createOwnerWebPilotGate(f,{enabled:true,walletFetch:f.walletFetch});assert.equal((await gate.authorize()).state,'denied');assert.equal(await gate.authorized(),false);assert.equal(f.calls.length,1);
});
test('existing read-only wallet gate confirms not-created owner, token change invalidates',async()=>{
 const f=fixture(),g=createOwnerWebPilotGate(f,{enabled:true,walletFetch:f.walletFetch});assert.equal((await g.authorize()).state,'ok');assert.equal(await g.authorized(),true);assert.deepEqual(f.calls,[['ravdic_wallet_snapshot_v1',{p_expected:owner,p_currency:'RUB'}]]);
 f.change();assert.equal(await g.authorized(),false);g.invalidate();assert.equal(await g.authorized(),false);
});
test('owner web UI mounts only after authorized click and closes on session change',async()=>{
 const f=fixture(),root=new El('section');root.hidden=true;let opened=0,closed=0;const viewFactory=()=>{opened++;return [{close:()=>closed++}];};
 assert.equal(mountOwnerWebPilot(root,f,{enabled:false,document:doc,viewFactory}),null);assert.equal(f.calls.length,0);
 mountOwnerWebPilot(root,f,{enabled:true,document:doc,viewFactory,gateFactory:(c,o)=>createOwnerWebPilotGate(c,{...o,walletFetch:f.walletFetch})});assert.equal(opened,0);await find(root,'Открыть закрытые функции').click();assert.equal(opened,1);assert.equal(f.calls.length,1);f.change();assert.equal(closed,1);assert.ok(find(root,'Данные очищены. Подтвердите доступ заново.'));
});
test('late authorization cannot mount after a changed account',async()=>{
 const f=fixture(),root=new El('section');let start,finish,mounts=0;const began=new Promise(r=>start=r);
 mountOwnerWebPilot(root,f,{enabled:true,document:doc,gateFactory:()=>({invalidate(){},authorize:async()=>{start();await new Promise(r=>finish=r);return {state:'ok'};},authorized:async()=>true}),viewFactory:()=>{mounts++;return [];}});
 const p=find(root,'Открыть закрытые функции').click();await began;f.change();finish();await p;assert.equal(mounts,0);
});
test('read-only gallery pilot rejects source/import/delete before any request and hides mutation controls',async()=>{
 const f=fixture();let calls=0;const api=createWebCloudGalleryPreview(f,{enabled:true,writeEnabled:false,baseUrl:'https://fixture.supabase.co',publishableKey:'fixture',fetcher:async()=>{calls++;return new Response('{"state":"ok","rows":[],"next":null}');}});
 const id='a'.repeat(32);assert.equal((await api.materialize(id,0)).state,'read_only');assert.equal((await api.remove(id,0,true)).state,'read_only');assert.equal((await api.existing()).state,'read_only');assert.equal(calls,0);
 const root=new El('section'),row={taskId:id,index:0,kind:'image',model:'fixture',createdAt:'2026-12-28T00:00:00Z',bytes:16};
 mountWebCloudGallery(root,{list:async()=>({state:'ok',rows:[row],next:null}),invalidate(){},close(){}},{enabled:true,writeEnabled:false,document:doc});
 await find(root,'Обновить галерею').click();assert.equal(find(root,'Удалить облачную копию'),undefined);assert.equal(find(root,'Готовые задачи'),undefined);assert.ok(find(root,'Открыть'));
});

test('single gate both modes authorizes once and timeout blocks late result',async()=>{
 const f=fixture(),root=new El('section');let resolveAuth,opened=0,invalidations=0;
 const gate={invalidate(){invalidations++;},authorize:()=>new Promise(r=>resolveAuth=r),authorized:async()=>true};
 mountOwnerWebPilot(root,f,{enabled:true,mode:'both',timeoutMs:5,document:doc,gateFactory:()=>gate,viewFactory:()=>{opened++;return [];}});
 const button=find(root,'Открыть закрытые функции');await button.click();assert.equal(button.disabled,false);assert.ok(find(root,'Сервер не ответил при проверке сеанса. Повторите проверку доступа.'));assert.equal(opened,0);assert.ok(invalidations>=2);resolveAuth({state:'ok'});await new Promise(r=>setTimeout(r,5));assert.equal(opened,0);
 gate.authorize=async()=>({state:'ok'});await button.click();assert.equal(opened,1);
});
test('no session denies before calling remote getUser, MFA or wallet',async()=>{const f=fixture();f.auth.getSession=async()=>({data:{session:null}});let remote=0;f.auth.getUser=async()=>{remote++;throw Error('unexpected network')};const g=createOwnerWebPilotGate(f,{enabled:true,walletFetch:f.walletFetch});assert.equal((await g.authorize()).state,'no_session');assert.equal(f.calls.length,0);assert.equal(remote,0);});

test('verified explicit JWT, one remote identity and MFA pass, one authoritative wallet RPC',async()=>{const f=fixture();let users=0,mfas=0;const getUser=f.auth.getUser,mfa=f.auth.mfa.getAuthenticatorAssuranceLevel;f.auth.getUser=async token=>{users++;assert.equal(token,f.token);return getUser()};f.auth.mfa.getAuthenticatorAssuranceLevel=async token=>{mfas++;assert.equal(token,f.token);return mfa()};const g=createOwnerWebPilotGate(f,{enabled:true,walletFetch:f.walletFetch});assert.equal((await g.authorize()).state,'ok');assert.equal(await g.authorized(),true);assert.equal(users,1);assert.equal(mfas,1);assert.equal(f.calls.length,1);f.change();assert.equal(await g.authorized(),false);});
test('verified MFA still required before any wallet call',async()=>{const f=fixture();f.auth.mfa.getAuthenticatorAssuranceLevel=async()=>({data:{currentLevel:'aal1',nextLevel:'aal2'}});const g=createOwnerWebPilotGate(f,{enabled:true,walletFetch:f.walletFetch});assert.equal((await g.authorize()).state,'mfa_required');assert.equal(f.calls.length,0);});

test('direct wallet dispatch bypasses even a never-resolving SDK rpc, and rejects bad origin/key',async()=>{const f=fixture();f.rpc=()=>new Promise(()=>{});const g=createOwnerWebPilotGate(f,{enabled:true,walletFetch:f.walletFetch});assert.equal((await g.authorize()).state,'ok');assert.equal(f.calls.length,1);f.supabaseUrl='https://wrong.invalid';assert.equal((await g.authorize()).state,'unavailable');assert.equal(f.calls.length,1);});
test('invalidating gate aborts exact wallet request and prevents late access',async()=>{const f=fixture();let began,seen;const started=new Promise(r=>began=r);const fetcher=async(_url,init)=>{seen=init.signal;began();return new Promise((resolve,reject)=>init.signal.addEventListener('abort',()=>reject(Error('abort')),{once:true}));};const g=createOwnerWebPilotGate(f,{enabled:true,walletFetch:fetcher});const p=g.authorize();await started;g.invalidate();assert.equal(seen.aborted,true);assert.equal((await p).state,'account_changed');assert.equal(await g.authorized(),false);});

test('slow wallet response within bounded time opens once, then cancels on account change',async()=>{const f=fixture(),root=new El('section');let opened=0;const gate={invalidate(){},authorize:async(progress)=>{progress('wallet');await new Promise(r=>setTimeout(r,30));return {state:'ok'};},authorized:async()=>true};mountOwnerWebPilot(root,f,{enabled:true,mode:'both',timeoutMs:100,document:doc,gateFactory:()=>gate,viewFactory:()=>{opened++;return [];}});await find(root,'Открыть закрытые функции').click();assert.equal(opened,1);});
