import test from 'node:test';
import assert from 'node:assert/strict';
import {mountAccountCloudPreview} from '../../account-cloud-preview-ui.mjs';
class El{constructor(tag){this.tag=tag;this.children=[];this.listeners={};this.textContent='';this.hidden=false;}append(...x){this.children.push(...x);}replaceChildren(...x){this.children=x;}setAttribute(){}addEventListener(n,f){this.listeners[n]=f;}click(){return this.listeners.click?.();}}
function f(overrides={}){
 const doc={createElement:tag=>new El(tag),addEventListener(){},removeEventListener(){}},root=new El('section');root.hidden=true;let changed,reads=0;
 const sample={state:'ready',minorUnits:2,balanceMinor:'999999999999999999',reservedMinor:'1',availableMinor:'999999999999999998',funds:[{fundType:'cash',availableMinor:'999999999999999998'}]};
 const profile={readProfile:async()=>({state:'ok',profile:{displayName:'Тест',username:'fixture',bio:'личное',language:'ru',timezone:'UTC'}}),sessions:async()=>({state:'ok',total:'2',rows:[{is_current:true,created_at:'2026-12-28T00:00:00Z'},{is_current:false,created_at:null}]}),invalidate(){},...overrides.profile};
 const wallet={snapshot:async()=>{reads++;return {state:'ok',data:sample};},history:async({kind})=>({state:'ok',rows:[{id:'x',amountMinor:'-101',operation:'charge',createdAt:'2026-12-28T00:00:00Z'}],next:null}),invalidate(){},...overrides.wallet};
 const auth={onAuthStateChange:fn=>{changed=fn;return {data:{subscription:{unsubscribe(){}}}};}};
 const flatten=n=>[n.textContent,...n.children.flatMap(flatten)];
 const find=(n,t)=>n.textContent===t?n:n.children.map(child=>find(child,t)).find(Boolean);
 return {doc,root,profile,wallet,auth,reads:()=>reads,change:()=>changed?.(),all:()=>flatten(root).join('|'),find:t=>find(root,t)};
}
test('disabled preview has no reads and leaves old profile slot hidden',()=>{const x=f();assert.equal(mountAccountCloudPreview(x.root,{enabled:false,...x,document:x.doc}),null);assert.equal(x.root.hidden,true);assert.equal(x.reads(),0);});
test('exact wallet amount, no mutation, private profile & sessions clear on auth change',async()=>{
 const x=f();mountAccountCloudPreview(x.root,{enabled:true,...x,document:x.doc});assert.equal(x.reads(),0);await x.find('Обновить облачный профиль').click();await x.find('Показать сеансы').click();await x.find('Посмотреть кошелёк').click();
 assert.ok(x.all().includes('9999999999999999.99 ₽'));assert.ok(x.all().includes('Доступно: 9999999999999999.98 ₽'));assert.ok(x.all().includes('Оплата: Выключена'));assert.ok(x.all().includes('личное'));assert.ok(x.all().includes('Другой сеанс'));
 await x.find('История операций').click();assert.ok(x.all().includes('-1.01 ₽'));x.change();assert.ok(!x.all().includes('личное'));assert.ok(!x.all().includes('9999999999999999.99'));assert.ok(!x.all().includes('-1.01'));assert.equal(x.find('История операций').disabled,true);
});
test('not created and unresolved wallet never shows invented zero or unlock history',async()=>{
 for(const data of [{state:'not_created'},{state:'reconciliation_required'}]){const x=f({wallet:{snapshot:async()=>({state:'ok',data})}});mountAccountCloudPreview(x.root,{enabled:true,...x,document:x.doc});await x.find('Посмотреть кошелёк').click();assert.ok(!x.all().includes('0.00 ₽'));assert.equal(x.find('История операций').disabled,true);}
});
test('late wallet response after account change never renders',async()=>{
 let start,finish;const started=new Promise(r=>{start=r;});const x=f({wallet:{snapshot:async()=>{start();await new Promise(r=>finish=r);return {state:'ok',data:{state:'ready',minorUnits:2,balanceMinor:'1000',reservedMinor:'0',availableMinor:'1000',funds:[]}};}}});
 mountAccountCloudPreview(x.root,{enabled:true,...x,document:x.doc});const pending=x.find('Посмотреть кошелёк').click();await started;x.change();finish();await pending;assert.ok(!x.all().includes('10.00 ₽'));assert.equal(x.find('История операций').disabled,true);
});
