import test from 'node:test';
import assert from 'node:assert/strict';
import {createNativeMultiClient} from '../shared-native-multi-client.mjs';
import {createNativeMulti041Transport} from '../native-multi-041-web-transport.mjs';
import {createNativeMulti041Fixture} from './native-multi-041-fixture.mjs';
import {textCatalog} from './fixtures/live-text-catalog-v29.mjs';
const a='11111111-1111-4111-8111-111111111111',b='22222222-2222-4222-8222-222222222222';
const ids=['gpt-6-sol','gpt-5-6-sol','gpt-5-6-luna','gpt-5-6-terra','gpt-4-1-mini','deepseek-v4-1-flash','deepseek-v3-2','deepseek-v3','gemini-3-7-flash','gemini-3-8-flash','gemini-2-5-flash-lite','grok-4-7','grok-4-6','grok-4','grok-4-3'];
const env=k=>k==='GENAPI_TEXT_PILOT_USER_IDS'?a:k==='GENAPI_TEXT_PILOT_MODELS'?ids.join(','):'';
function setup(enabled=true){
 let owner=a,sessionOwner=a,token='fixture-one',invalidated=0;const server=createNativeMulti041Fixture(textCatalog(env,a)),listeners=[];
 const client={auth:{getUser:async()=>({data:{user:{id:sessionOwner}}}),getSession:async()=>({data:{session:{user:{id:sessionOwner},access_token:token}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1',nextLevel:'aal1'}})},onAuthStateChange(cb){listeners.push(cb);return{data:{subscription:{unsubscribe(){}}}};}},functions:{async invoke(name,{body,headers}){assert.equal(name,'genapi');assert.equal(headers.Authorization,'Bearer '+token);return {data:await server.post(body)};}}};
 const transport=createNativeMulti041Transport(client,{enabled,getOwner:()=>owner,onInvalidate:()=>invalidated++});
 const api=createNativeMultiClient(transport.post,{owner:a});
 return {server,transport,api,invalidated:()=>invalidated,changeOwner(){sessionOwner=b;token='fixture-two';for(const cb of listeners)cb('SIGNED_IN',{user:{id:b},access_token:token});}};
}
async function initialize(f){await f.api.capabilities();await f.api.models();await f.api.listAll();}
test('default-off and server closed incapable of invoking any generation',async()=>{
 const off=setup(false);await assert.rejects(off.api.capabilities());assert.equal(off.server.calls.length,0);
 const closed=setup();closed.server.setEnabled(false);await assert.rejects(closed.api.capabilities());assert.equal(closed.server.advances.length,0);
});
test('confirmed 15 stable participants in exact selection order, explicit paid-step permit and server-confirmed delete',async()=>{
 const f=setup();await initialize(f);const keys=[...ids].reverse();
 const round=await f.api.start({prompt:'synthetic request',participants:f.api.participants(keys),sequential:true});
 assert.equal(round.status,'ready');assert.deepEqual(round.participants.map(p=>p.modelId),keys);
 const blocked=await f.api.run(round);assert.equal(blocked.interrupted,true);assert.equal(f.server.advances.length,0);
 const confirmed=await f.api.status(round.id);f.transport.beginAdvance(confirmed);
 const final=await f.api.run(confirmed);f.transport.endAdvance();
 assert.equal(final.status,'completed');assert.deepEqual(f.server.advances.map(r=>r.modelId),keys);assert.deepEqual(f.server.advances.map(r=>r.index),keys.map((_,i)=>i));
 const list=await f.api.listAll();assert.equal(list.length,1);const history=await f.api.restoreAll(round.chatId,round.branchId);assert.equal(history.length,16);assert.equal(history[0].role,'user');assert.deepEqual(history.slice(1).map(m=>m.participant_id),keys);
 f.server.setFailDelete(true);await assert.rejects(f.api.remove([round.chatId],true));assert.equal((await f.api.listAll()).length,1);
 f.server.setFailDelete(false);await f.api.remove([round.chatId],true);assert.equal((await f.api.listAll()).length,0);
});
test('lost advance receipt stops after one saved response; account switch cannot advance',async()=>{
 const f=setup();await initialize(f);const r=await f.api.start({prompt:'synthetic lost receipt',participants:f.api.participants(ids.slice(0,3)),sequential:true});
 f.server.loseAdvance();f.transport.beginAdvance(r);const interrupted=await f.api.run(r);f.transport.endAdvance();
 assert.equal(interrupted.interrupted,true);assert.equal(f.server.advances.length,1);assert.equal(interrupted.currentIndex,1);
 const verified=await f.api.status(r.id);assert.equal(verified.currentIndex,1);assert.equal(f.server.advances.length,1);f.changeOwner();
 assert.ok(f.invalidated()>0);assert.throws(()=>f.transport.beginAdvance(verified));await assert.rejects(f.api.status(r.id));assert.equal(f.server.advances.length,1);
});
test('lost create receipt can only be checked, wrong reply identity interrupts automatic progression',async()=>{
 const f=setup();await initialize(f);f.server.loseCreate();
 const r=await f.api.start({prompt:'synthetic create ack lost',participants:f.api.participants(ids.slice(0,3)),sequential:true});assert.equal(r.interrupted,true);assert.equal(f.server.advances.length,0);
 assert.throws(()=>f.transport.beginAdvance(r));const confirmed=await f.api.status(r.id);
 f.server.wrongReply();f.transport.beginAdvance(confirmed);const stopped=await f.api.run(confirmed);f.transport.endAdvance();assert.equal(stopped.interrupted,true);assert.equal(f.server.advances.length,1);
});
