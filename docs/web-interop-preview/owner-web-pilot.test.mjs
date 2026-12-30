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
 f.rpc=async(name,args)=>{f.calls.push([name,args]);return f.allowed?{data:missing}:{error:{code:'42501'}};};f.walletFetch=async(url,init)=>{f.calls.push([new URL(url).pathname.split('/').at(-1),JSON.parse(init.body)]);return f.allowed?new Response(JSON.stringify(missing),{headers:{'content-type':'application/json'}}):new Response('{}',{status:403,headers:{'content-type':'application/json'}});};f.change=()=>{f.id=other;f.token='changed';cb?.();};return f;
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
 mountOwnerWebPilot(root,f,{enabled:true,document:doc,viewFactory,gateFactory:(client,opts)=>createOwnerWebPilotGate(client,{...opts,walletFetch:f.walletFetch})});assert.equal(opened,0);await find(root,'Открыть закрытые функции').click();assert.equal(opened,1);assert.equal(f.calls.length,1);f.change();assert.equal(closed,1);assert.ok(find(root,'Данные очищены. Подтвердите доступ заново.'));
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
