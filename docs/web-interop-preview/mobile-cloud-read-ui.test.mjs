import test from 'node:test';
import assert from 'node:assert/strict';
import {mountMobileCloudRead} from '../../mobile-cloud-read-ui.mjs';
class El{constructor(tag){this.tag=tag;this.children=[];this.listeners={};this.textContent='';this.hidden=false;}append(...x){this.children.push(...x);}replaceChildren(...x){this.children=x;}setAttribute(){}addEventListener(n,f){this.listeners[n]=f;}click(){return this.listeners.click?.();}}
const row={id:'fixture-chat',payload:{title:'Прежний чат',model:'Тест ИИ',messages:['<img src=x onerror=evil()>','Ответ'],roles:['user','assistant'],attachments:[{name:'fixture.png',size:5,path:'private/test'}],pinned:false,archived:false,uncertain:false,error:null}};
function fixture(overrides={}){
 let calls=[],changed;const doc={createElement:tag=>new El(tag),addEventListener(){},removeEventListener(){}},root=new El('section');root.hidden=true;
 const api={listChats:async p=>{calls.push(p);return {state:'ok',rows:[row],tombstones:[{id:'deleted-secret',revision:1}],nextAfter:null};},readWorkspace:async kind=>{calls.push(kind);return {state:'ok',payload:kind==='projects'?[{name:'Проект',description:'Описание',notes:'Заметки',instructions:'Инструкция',tasks:[{name:'задача',done:true,priority:3,deadline:'2026-12-29'}]}]:kind==='tasks'?{names:['одинаково','одинаково'],done:[1]}:[]};},invalidate(){},...overrides};
 const auth={onAuthStateChange:f=>{changed=f;return {data:{subscription:{unsubscribe(){}}}};}};
 const find=(n,t)=>n.textContent===t?n:n.children.map(c=>find(c,t)).find(Boolean),all=n=>[n.textContent,...n.children.flatMap(all)];
 return {doc,root,api,auth,calls,find:t=>find(root,t),text:()=>all(root).join('|'),change:()=>changed?.()};
}
test('disabled cloud reader is invisible and no requests',()=>{const f=fixture();assert.equal(mountMobileCloudRead(f.root,f.api,{enabled:false,auth:f.auth,document:f.doc}),null);assert.ok(f.root.hidden);assert.equal(f.calls.length,0);});
test('explicit own chat read, render literal text only, tombstones and private paths never displayed',async()=>{
 const f=fixture();mountMobileCloudRead(f.root,f.api,{enabled:true,auth:f.auth,document:f.doc});assert.equal(f.calls.length,0);await f.find('Загрузить переписки').click();assert.deepEqual(f.calls,[{after:null,maxPages:1}]);await f.find('Прежний чат').click();assert.ok(f.text().includes('<img src=x onerror=evil()>'));assert.ok(f.text().includes('fixture.png'));assert.ok(!f.text().includes('private/test'));assert.ok(!f.text().includes('deleted-secret'));f.change();assert.ok(!f.text().includes('Ответ'));
});
test('projects priority/deadline and same-name tasks remain distinct, no writes',async()=>{
 const f=fixture();mountMobileCloudRead(f.root,f.api,{enabled:true,document:f.doc});await f.find('Загрузить проекты').click();assert.ok(f.text().includes('приоритет 3'));assert.ok(f.text().includes('2026-12-29'));await f.find('Загрузить задачи').click();assert.ok(f.text().includes('○ одинаково'));assert.ok(f.text().includes('✓ одинаково'));assert.deepEqual(f.calls,['projects','tasks']);
});
test('late cloud chat response after account switch is discarded',async()=>{
 let started,finish;const begin=new Promise(r=>started=r);const f=fixture({listChats:async()=>{started();await new Promise(r=>finish=r);return {state:'ok',rows:[row],nextAfter:null};}});mountMobileCloudRead(f.root,f.api,{enabled:true,auth:f.auth,document:f.doc});const pending=f.find('Загрузить переписки').click();await begin;f.change();finish();await pending;assert.ok(!f.text().includes('Прежний чат'));
});

test('write controls are separately disabled and explicit edit consumes displayed revision',async()=>{
 const calls=[];const f=fixture({listChats:async()=>({state:'ok',rows:[{...row,revision:7}],nextAfter:null}),editChatMetadata:async(...args)=>{calls.push(args);return {state:'saved',revision:8};},setTaskDone:async()=>({state:'saved'})});
 mountMobileCloudRead(f.root,f.api,{enabled:true,editEnabled:false,document:f.doc});await f.find('Загрузить переписки').click();await f.find('Прежний чат').click();assert.equal(f.find('Закрепить'),undefined);
 mountMobileCloudRead(f.root,f.api,{enabled:true,editEnabled:true,document:f.doc});await f.find('Загрузить переписки').click();await f.find('Прежний чат').click();await f.find('Закрепить').click();
 assert.deepEqual(calls,[['fixture-chat',7,{pinned:true},{confirmed:true}]]);assert.equal(f.find('Прежний чат'),undefined);assert.ok(f.text().includes('Обновите список'));
});
test('explicit same-name task edit uses exact index and revision; conflict clears old view',async()=>{
 const calls=[];const f=fixture({readWorkspace:async()=>({state:'ok',payload:{names:['T','T'],done:[]},revision:4}),editChatMetadata:async()=>({state:'saved'}),setTaskDone:async(args)=>{calls.push(args);return {state:'conflict',revision:5};}});
 mountMobileCloudRead(f.root,f.api,{enabled:true,editEnabled:true,document:f.doc});await f.find('Загрузить задачи').click();await f.find('Задача №2 · Выполнить').click();
 assert.deepEqual(calls,[{kind:'tasks',revision:4,index:1,done:true,projectId:null,confirmed:true}]);assert.ok(f.text().includes('Данные изменились'));assert.equal(f.find('Задача №2 · Выполнить'),undefined);
});
