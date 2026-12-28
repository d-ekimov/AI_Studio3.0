import test from 'node:test';
import assert from 'node:assert/strict';
import {createWebTextCatalogPreview} from '../../web-text-catalog-preview.mjs';
import {mountWebTextCatalog} from '../../web-text-catalog-ui.mjs';
import {textCatalog} from '../../supabase/functions/genapi/text-catalog.mjs';
const owner='10000000-0000-4000-8000-000000000001',other='10000000-0000-4000-8000-000000000002';
function fixture(){
 const f={id:owner,token:'synthetic',calls:[],next:'aal1',aal:'aal1',result:JSON.parse(JSON.stringify(textCatalog(n=>n==='GENAPI_TEXT_PILOT_USER_IDS'?owner:n==='GENAPI_TEXT_PILOT_MODELS'?'grok-4-6,gpt-4-1-mini':'',owner)))};
 f.auth={getUser:async()=>({data:{user:{id:f.id}}}),getSession:async()=>({data:{session:{user:{id:f.id},access_token:f.token}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:f.aal,nextLevel:f.next}})}};
 f.functions={invoke:async(name,args)=>{f.calls.push([name,args]);return {data:f.result};}};return f;
}
test('default disabled; actual server catalog groups 15 exact stable IDs; respects availability',async()=>{
 const f=fixture(),off=createWebTextCatalogPreview(f),c=createWebTextCatalogPreview(f,{enabled:true});assert.equal((await off.load()).state,'not_enabled');assert.equal(f.calls.length,0);
 const r=await c.load();assert.equal(r.state,'ok');assert.equal(r.models.length,15);assert.deepEqual([...new Set(r.models.map(m=>m.family))],['openai','deepseek','gemini','grok']);
 assert.deepEqual(f.calls,[['genapi',{body:{action:'catalog'},headers:{Authorization:'Bearer synthetic'}}]]);
 assert.deepEqual(await c.select(['grok-4-6','gpt-4-1-mini']),{state:'ok',ids:['grok-4-6','gpt-4-1-mini']});assert.equal((await c.select(['grok-4-7'])).state,'unavailable_model');assert.equal((await c.select(['grok-3'])).state,'invalid');assert.equal((await c.select(['grok-4-6','grok-4-6'])).state,'invalid');assert.equal(f.calls.length,1);
});
test('unconfirmed MFA, account/token change or catalog spoof fail without cached selection',async()=>{
 const f=fixture(),c=createWebTextCatalogPreview(f,{enabled:true});f.next='aal2';assert.equal((await c.load()).state,'denied');assert.equal(f.calls.length,0);f.aal='aal2';await c.load();f.token='rotated';assert.equal((await c.select(['grok-4-6'])).state,'refresh_required');
 for(const mut of [x=>x.models[0].family='grok',x=>x.models[0].pricing={},x=>x.models.push(x.models[0]),x=>x.chatLengthLimits.long=9000]){
  const z=fixture();mut(z.result);assert.equal((await createWebTextCatalogPreview(z,{enabled:true}).load()).state,'invalid_response');
 }
 const q=fixture(),y=createWebTextCatalogPreview(q,{enabled:true});q.functions.invoke=async()=>{q.id=other;return {data:q.result};};assert.equal((await y.load()).state,'account_changed');
});
class El{constructor(tag){this.tag=tag;this.children=[];this.listeners={};this.textContent='';this.hidden=false;this.value='';}append(...x){this.children.push(...x);}replaceChildren(...x){this.children=x;}setAttribute(){}addEventListener(n,f){this.listeners[n]=f;}click(){return this.listeners.click?.();}}
test('browser catalog preview selection is disabled by default and explicit choices never dispatch',async()=>{
 const f=fixture(),api=createWebTextCatalogPreview(f,{enabled:true}),doc={createElement:t=>new El(t),addEventListener(){},removeEventListener(){}},root=new El('section');root.hidden=true;
 assert.equal(mountWebTextCatalog(root,api,{enabled:false,document:doc}),null);assert.ok(root.hidden);
 let authChanged;mountWebTextCatalog(root,api,{enabled:true,document:doc,auth:{onAuthStateChange:fn=>{authChanged=fn;return {data:{subscription:{unsubscribe(){}}}};}}});
 const find=(node,label)=>node.textContent===label?node:node.children.map(c=>find(c,label)).find(Boolean);
 await find(root,'Обновить каталог').click();await find(root,'Добавить выбранную модель').click();await find(root,'Подтвердить список').click();
 assert.ok(find(root,'Выбор подтверждён. Генерация не запускалась.'));assert.equal(f.calls.length,1);authChanged();assert.ok(find(root,'Каталог очищен. Обновите после входа.'));assert.equal(find(root,'Подтвердить список').disabled,true);
});
