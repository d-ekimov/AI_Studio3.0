import test from 'node:test';
import assert from 'node:assert/strict';
import {mountOwnerPreviewPage,OWNER_LEGACY_HISTORY_ENABLED,OWNER_PREVIEW_PAGE_ENABLED} from '../../owner-preview-bootstrap.mjs';
import {mountOwnerWebPilot,mountOwnerLegacyHistory} from '../../owner-web-pilot.mjs';
class El{constructor(tag){this.tag=tag;this.children=[];this.listeners={};this.textContent='';this.hidden=false;}append(...x){this.children.push(...x);}replaceChildren(...x){this.children=x;}setAttribute(){}addEventListener(n,f){this.listeners[n]=f;}click(){return this.listeners.click?.();}}
const doc={createElement:t=>new El(t),addEventListener(){},removeEventListener(){},hidden:false};
const find=(n,t)=>n.textContent===t?n:n.children.map(x=>find(x,t)).find(Boolean);
test('owner-approved page enables history, while public mount defaults remain off; explicit flag only',()=>{
 assert.equal(OWNER_PREVIEW_PAGE_ENABLED,true);assert.equal(OWNER_LEGACY_HISTORY_ENABLED,true);
 const root=new El('main'),client={auth:{}},calls=[];
 const mount=(a,b,c)=>{calls.push(c);return {clear(){},close(){}};};
 mountOwnerPreviewPage(root,client,{enabled:true,document:doc,mount});assert.equal(calls[0].legacyEnabled,false);
 mountOwnerPreviewPage(root,client,{enabled:true,legacyEnabled:true,document:doc,mount});assert.equal(calls[1].legacyEnabled,true);
});
test('existing gate must succeed before history views can mount, and clear closes them',async()=>{
 const root=new El('main'),client={auth:{}},calls=[];let result='denied',closed=0;
 const gateFactory=()=>({invalidate(){},authorize:async()=>({state:result}),authorized:async()=>true});
 const viewFactory=(mode,panel,api,document,opts)=>{calls.push(opts);return [{close(){closed++;}}];};
 const ctl=mountOwnerWebPilot(root,client,{enabled:true,legacyEnabled:true,document:doc,gateFactory,viewFactory});
 await find(root,'Открыть закрытые функции').click();assert.equal(calls.length,0);
 result='ok';await find(root,'Открыть закрытые функции').click();assert.deepEqual(calls,[{legacyEnabled:true}]);
 ctl.clear();assert.equal(closed,1);
});
test('legacy viewer factory is not created by default or on mount without a click',async()=>{
 const root=new El('main'),client={auth:{}},calls=[];let factories=0,closed=0;
 const readerFactory=()=>{factories++;return {list:async x=>{calls.push(['list',x]);return {state:'ok',data:{rows:[],next_after:null}};},invalidate(){},close(){closed++;}}};
 assert.equal(mountOwnerLegacyHistory(root,client,{readerFactory,document:doc}),null);assert.equal(factories,0);
 const ctl=mountOwnerLegacyHistory(root,client,{enabled:true,readerFactory,document:doc});assert.equal(factories,1);assert.deepEqual(calls,[]);
 await find(root,'Загрузить историю сайта').click();assert.deepEqual(calls,[['list',null]]);ctl.close();assert.equal(closed,1);assert.equal(root.hidden,true);
});
