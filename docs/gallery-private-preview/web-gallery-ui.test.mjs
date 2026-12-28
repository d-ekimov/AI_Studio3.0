import test from 'node:test';
import assert from 'node:assert/strict';
import {mountWebCloudGallery} from '../../cloud-gallery-preview-ui.mjs';
class El{
 constructor(tag){this.tagName=tag;this.children=[];this.listeners={};this.textContent='';this.hidden=false;}
 append(...x){this.children.push(...x);}
 replaceChildren(...x){this.children=[...x];}
 setAttribute(k,v){this[k]=v;}
 addEventListener(n,f){this.listeners[n]=f;}
 click(){return this.listeners.click?.();}
}
function fixture(overrides={}){
 const doc={createElement:tag=>new El(tag),addEventListener(){},removeEventListener(){}},root=new El('section'),calls=[];root.hidden=true;
 const source={taskId:'a'.repeat(32),index:0,kind:'image',model:'Тест',createdAt:0};
 const item={...source,bytes:16,createdAt:'2026-12-28T10:00:00Z',mime:'image/png'};
 let callback,revoked=0;
 const api={list:async()=>({state:'ok',rows:[item],next:null}),existing:async()=>({state:'ok',items:[source],next:null}),
  open:async()=>({state:'ok',objectUrl:'blob:fixture/1',release:()=>{revoked++;}}),
  materialize:async(t,i)=>{calls.push(['copy',t,i]);return {state:'ready'};},
  remove:async(t,i,c)=>{calls.push(['remove',t,i,c]);return {state:'deleted'};},invalidate:()=>calls.push(['invalidate']),close:()=>calls.push(['close']),...overrides};
 const auth={onAuthStateChange:f=>{callback=f;return {data:{subscription:{unsubscribe:()=>calls.push(['unsub'])}}};}};
 const find=(node,text)=>node.textContent===text?node:node.children.map(n=>find(n,text)).find(Boolean);
 const findTag=(node,tag)=>node.tagName===tag?node:node.children.map(n=>findTag(n,tag)).find(Boolean);
 return {doc,root,api,auth,calls,item,source,find:text=>find(root,text),findTag:tag=>findTag(root,tag),change:()=>callback?.(),revoked:()=>revoked};
}
test('disabled UI leaves host hidden and does no calls',()=>{
 const f=fixture();assert.equal(mountWebCloudGallery(f.root,f.api,{enabled:false,auth:f.auth,document:f.doc}),null);assert.equal(f.root.hidden,true);assert.equal(f.calls.length,0);
});
test('explicit refresh, open private blob, clear on auth switch, close revokes',async()=>{
 const f=fixture(),c=mountWebCloudGallery(f.root,f.api,{enabled:true,auth:f.auth,document:f.doc});
 assert.equal(f.root.hidden,false);assert.equal(f.find('Открыть'),undefined);
 await f.find('Обновить галерею').click();await f.find('Открыть').click();assert.equal(f.findTag('img').src,'blob:fixture/1');
 f.change();assert.equal(f.findTag('img'),undefined);assert.equal(f.revoked(),1);assert.equal(f.find('Открыть'),undefined);c.close();assert.equal(f.root.hidden,true);
});
test('copy only after explicit source and delete only with confirmation',async()=>{
 const f=fixture();let yes=false;mountWebCloudGallery(f.root,f.api,{enabled:true,document:f.doc,confirmDelete:()=>yes});
 await f.find('Готовые задачи').click();assert.equal(f.calls.length,0);await f.find('Сохранить копию').click();assert.deepEqual(f.calls,[['copy',f.source.taskId,0]]);
 await f.find('Обновить галерею').click();await f.find('Удалить облачную копию').click();assert.equal(f.calls.length,1);yes=true;
 await f.find('Удалить облачную копию').click();assert.deepEqual(f.calls[1],['remove',f.item.taskId,0,true]);assert.equal(f.find('Открыть'),undefined);
});
test('late blob after account switch released and never inserted',async()=>{
 let finish,begin;const started=new Promise(r=>{begin=r;});let release=0;const f=fixture({open:async()=>{begin();await new Promise(r=>{finish=r;});return {state:'ok',objectUrl:'blob:late',release:()=>release++};}});
 mountWebCloudGallery(f.root,f.api,{enabled:true,auth:f.auth,document:f.doc});
 await f.find('Обновить галерею').click();const task=f.find('Открыть').click();await started;f.change();finish();await task;assert.equal(release,1);assert.equal(f.findTag('img'),undefined);
});
