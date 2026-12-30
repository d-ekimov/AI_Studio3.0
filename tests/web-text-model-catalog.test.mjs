import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import {textCatalog,resolveTextModel,CHAT_LENGTH_LIMITS} from './fixtures/live-text-catalog-v29.mjs';
import {createWebTextCatalogPreview} from '../web-text-catalog-preview.mjs';
import {modelKey,stableModelId,isLegacyTextModel,assertPlainTextRoute,familyTitles} from '../web-text-model-routing.mjs';
const a='11111111-1111-4111-8111-111111111111',b='22222222-2222-4222-8222-222222222222';
const expected={
 'gpt-6-sol':'gpt-6-sol','gpt-5-6-sol':'gpt-5-6-sol','gpt-5-6-luna':'gpt-5-6-luna','gpt-5-6-terra':'gpt-5-6-terra','gpt-4-1-mini':'gpt-4.1-mini',
 'deepseek-v4-1-flash':'deepseek-v4-1-flash','deepseek-v3-2':'deepseek-chat','deepseek-v3':'deepseek-v3',
 'gemini-3-7-flash':'gemini-3-7-flash','gemini-3-8-flash':'gemini-3-8-flash','gemini-2-5-flash-lite':'gemini-2-5-flash-lite',
 'grok-4-7':'grok-4-7','grok-4-6':'grok-4-6','grok-4':'grok-4','grok-4-3':'grok-4-3'
};
const env=k=>k==='GENAPI_TEXT_PILOT_USER_IDS'?a:k==='GENAPI_TEXT_PILOT_MODELS'?Object.keys(expected).join(','):'';
test('exact deployed server catalog, stable keys, distinct routes and token limits; no provider',()=>{
 const rows=textCatalog(env,a).models;assert.equal(rows.length,15);assert.equal(new Set(rows.map(m=>m.id)).size,15);assert.deepEqual(CHAT_LENGTH_LIMITS,{short:512,medium:1024,long:2048});assert.ok(rows.every(m=>m.available));
 assert.equal(new Set(rows.map(m=>modelKey(m.id))).size,15);
 for(const row of rows){const key=modelKey(row.id);assert.equal(stableModelId(key),row.id);const r=resolveTextModel(key,env,a);assert.equal(r.id,row.id);assert.equal(r.route||row.id,expected[row.id]);assert.equal(isLegacyTextModel(key),!!r.alias);}
 assert.equal(rows.find(m=>m.id==='gpt-4-1-mini').maxOutputTokens,4096);assert.equal(rows.find(m=>m.id==='gemini-2-5-flash-lite').maxOutputTokens,8192);assert.equal(rows.find(m=>m.id==='grok-4-6').maxOutputTokens,128000);assert.equal(rows.find(m=>m.id==='grok-4').maxOutputTokens,null);
 assert.equal(textCatalog(env,b).models.filter(x=>x.available).length,3);for(const id of ['grok-3','grok-4-1','gemini-2-5-flash'])assert.equal(resolveTextModel(id,env,a).unavailable,true);
 assert.deepEqual(Object.values(familyTitles),['GPT','DeepSeek','Gemini','Grok']);
});
test('account-scoped catalog rejects unavailable route or switched shell owner before generation',async()=>{
 let owner=a,sessionOwner=a,token='fixture-one',calls=0;
 const client={auth:{getUser:async()=>({data:{user:{id:sessionOwner}}}),getSession:async()=>({data:{session:{user:{id:sessionOwner},access_token:token}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1',nextLevel:'aal1'}})}},functions:{invoke:async(name,options)=>{calls++;assert.equal(name,'genapi');assert.deepEqual(options.body,{action:'catalog'});assert.equal(options.headers.Authorization,'Bearer '+token);return {data:textCatalog(env,sessionOwner)};}}};
 const api=createWebTextCatalogPreview(client,{enabled:true,expectedOwner:()=>owner});
 const cat=await api.load();assert.equal(cat.state,'ok');assert.equal(cat.models.length,15);assert.equal((await api.select(['grok-4-6'])).state,'ok');
 sessionOwner=b;token='fixture-two';assert.equal((await api.select(['grok-4-6'])).state,'refresh_required');assert.equal((await api.load()).state,'denied');assert.equal(calls,1);
 owner=b;assert.equal((await api.load()).state,'ok');assert.equal((await api.select(['grok-4-6'])).state,'unavailable_model');assert.equal((await api.select(['gpt-6-sol'])).state,'ok');
});
test('new model text-only restriction and exact response verification',async()=>{
 assert.throws(()=>assertPlainTextRoute('grok-4-6',{research:true}));assert.throws(()=>assertPlainTextRoute('gpt-4-1-mini',{attachments:true}));assert.doesNotThrow(()=>assertPlainTextRoute('chatgpt',{research:true,attachments:true}));
 const requests=[];let responseId='grok-4-6',sessionOwner=a;
 const client={auth:{getSession:async()=>({data:{session:{user:{id:sessionOwner},access_token:'fixture-token'}}})},functions:{invoke:async(name,opts)=>{requests.push(opts);return {data:{content:'synthetic',modelId:responseId}};}}};
 const sandbox={window:{}};vm.runInNewContext(readFileSync(new URL('../genapi-client.js',import.meta.url),'utf8'),sandbox);
 const api=sandbox.window.AIStudioGenAPI.create(client);
 await api.chat('grok-4-6',[{role:'user',content:'text'}],{expectedModelId:'grok-4-6',expectedOwner:a});
 assert.equal(requests[0].body.model,'grok-4-6');assert.equal(requests[0].headers.Authorization,'Bearer fixture-token');assert.equal(Object.hasOwn(requests[0].body,'answerRequestId'),false);
 responseId='grok-4';await assert.rejects(api.chat('grok-4-6',[{role:'user',content:'text'}],{expectedModelId:'grok-4-6',expectedOwner:a}),/точную модель/);
 await assert.rejects(api.chat('grok-4-6',[{role:'user',content:'text',attachments:[{id:'fixture'}]}],{expectedModelId:'grok-4-6',expectedOwner:a}),/несовместимый/);
 sessionOwner=b;await assert.rejects(api.chat('grok-4-6',[{role:'user',content:'text'}],{expectedModelId:'grok-4-6',expectedOwner:a}),/Аккаунт изменился/);assert.equal(requests.length,2);
});
