import test from 'node:test';
import assert from 'node:assert/strict';
import {createWorkspaceIdentityPreviewV2,stableGroups,validTaskValue} from './workspace-identity-preview-v2.mjs';
const a='10000000-0000-4000-8000-000000000001',b='10000000-0000-4000-8000-000000000002',m='20000000-0000-4000-8000-000000000001',next='20000000-0000-4000-8000-000000000002';
const id0='30000000-0000-4000-8000-000000000001',id1='30000000-0000-4000-8000-000000000002',id2='30000000-0000-4000-8000-000000000003',id3='30000000-0000-4000-8000-000000000004';
const taskPayload={names:['Same','Same'],done:[1]},projectPayload=[{id:'p1',name:'P1',description:'D',notes:'N',instructions:'I',archived:false,tasks:[{name:'Same',done:false,priority:3,deadline:'2027-01-03'}]},{id:'p2',name:'P2',description:'D2',notes:'N2',instructions:'I2',archived:true,tasks:[{name:'Same',done:true,priority:1,deadline:null}]}];
const taskMap=[{project_id:null,slot:0,task_id:id0},{project_id:null,slot:1,task_id:id1}],projectMap=[{project_id:'p1',slot:0,task_id:id0},{project_id:'p2',slot:0,task_id:id1}];
const ready=(kind='tasks',map=kind==='tasks'?taskMap:projectMap)=>({status:'ready',kind,revision:1,mutation_id:m,identities:map});
const source=(kind='tasks',payload=kind==='tasks'?taskPayload:projectPayload)=>({status:'ready',kind,revision:1,mutation_id:m,payload});
const response=v=>new Response(JSON.stringify(v),{headers:{'content-type':'application/json'}});
function fixture(){
 const f={id:a,token:'synthetic-token',calls:[],authCalls:0,subs:new Set(),reply:null};
 const client={supabaseUrl:'https://fixture.supabase.co',supabaseKey:'sb_publishable_fixture',auth:{
  getSession:async()=>{f.authCalls++;return {data:{session:{user:{id:f.id},access_token:f.token}}};},
  getUser:async token=>{assert.equal(token,f.token);return {data:{user:{id:f.id}}};},
  mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1',nextLevel:'aal1'}})},
  onAuthStateChange:fn=>{f.subs.add(fn);return {data:{subscription:{unsubscribe(){f.subs.delete(fn);}}}};}
 },rpc(){throw Error('v1 SDK must not be used by stable candidate');}};
 f.client=client;f.change=()=>{f.id=b;f.token='other-token';for(const cb of [...f.subs])cb();};
 f.fetcher=async(url,init)=>{const u=new URL(url),name=u.pathname.split('/').at(-1),body=JSON.parse(init.body);assert.equal(u.origin,'https://fixture.supabase.co');assert.equal(init.method,'POST');assert.equal(init.headers.Authorization,'Bearer '+f.token);assert.equal(init.headers.apikey,'sb_publishable_fixture');assert.equal(init.cache,'no-store');assert.equal(init.credentials,'omit');assert.equal(init.redirect,'error');assert.equal(body.p_expected_user,f.id);f.calls.push([name,body]);if(f.reply)return f.reply(name,body,init);
  if(name.endsWith('identity_read_v2'))return response(ready(body.p_kind));
  if(name.endsWith('workspace_read_v1'))return response(source(body.p_kind));
  if(name.endsWith('identity_mutate_v2'))return response({status:'saved',kind:body.p_kind,revision:body.p_revision+1,mutation_id:body.p_mutation,task_id:body.p_operation.id});
  throw Error('unexpected RPC '+name);
 };
 f.api=opts=>createWorkspaceIdentityPreviewV2(client,{enabled:true,fetcher:f.fetcher,newId:()=>next,...opts});
 return f;
}
test('default disabled has no auth, subscription, network; strict slot mapping rejects duplicates',async()=>{
 const f=fixture(),off=f.api({enabled:false});
 assert.equal((await off.read('tasks')).state,'not_enabled');assert.equal((await off.enroll({confirmed:true})).state,'not_enabled');assert.equal((await off.mutate({confirmed:true})).state,'not_enabled');assert.equal(f.authCalls,0);assert.equal(f.calls.length,0);assert.equal(f.subs.size,0);
 assert.equal(stableGroups('tasks',taskPayload,[taskMap[0],{...taskMap[1],task_id:id0}]),null);
 assert.equal(stableGroups('tasks',taskPayload,[taskMap[0],{...taskMap[1],slot:2}]),null);
 assert.equal(stableGroups('projects',projectPayload,[projectMap[0],{...projectMap[1],project_id:'p3'}]),null);
 assert.equal(validTaskValue('projects',{name:'X',done:false,priority:1,deadline:'2027-99-99'}),false);
});
test('read uses exact v2 + v1 revision and mutation, no fallback on drift or malformed identities',async()=>{
 const f=fixture(),api=f.api();const r=await api.read('tasks');
 assert.equal(r.state,'ready');assert.deepEqual(r.groups[0].tasks.map(t=>[t.id,t.value.name,t.value.done]),[[id0,'Same',false],[id1,'Same',true]]);
 assert.deepEqual(f.calls,[['ai_mobile_workspace_identity_read_v2',{p_expected_user:a,p_kind:'tasks'}],['ai_mobile_workspace_read_v1',{p_expected_user:a,p_kind:'tasks'}]]);
 f.calls=[];f.reply=()=>response({status:'legacy_conflict',kind:'tasks',revision:2});
 assert.equal((await api.read('tasks')).state,'legacy_conflict');assert.equal(f.calls.length,1);
 assert.equal((await api.enroll({kind:'tasks',revision:1,mutationId:m,confirmed:true})).state,'refresh_required');
 assert.equal((await api.mutate({kind:'tasks',revision:1,mutationId:m,operation:{action:'delete',id:id0},confirmed:true})).state,'refresh_required');assert.equal(f.calls.length,1);
 f.calls=[];f.reply=name=>response(name.endsWith('identity_read_v2')?ready('tasks',[taskMap[0],{...taskMap[1],task_id:id0}]):source());assert.equal((await api.read('tasks')).state,'invalid_response');
 f.reply=name=>response(name.endsWith('identity_read_v2')?ready():{...source(),revision:2});assert.equal((await api.read('tasks')).state,'refresh_required');api.close();
});
test('explicit enrollment only; exact cached revision and mutation, no raw task content in not-enrolled view',async()=>{
 const f=fixture(),api=f.api();f.reply=name=>response(name.endsWith('identity_read_v2')?{status:'not_enrolled',kind:'tasks',revision:1,mutation_id:m}:name.endsWith('workspace_read_v1')?source():ready());
 assert.deepEqual(await api.read('tasks'),{state:'not_enrolled',kind:'tasks',revision:1,mutationId:m,taskCount:2});
 assert.equal(f.calls.length,2);
 assert.equal((await api.enroll({kind:'tasks',revision:1,mutationId:m})).state,'consent_required');assert.equal(f.calls.length,2);
 assert.equal((await api.enroll({kind:'tasks',revision:2,mutationId:m,confirmed:true})).state,'refresh_required');
 await api.read('tasks');assert.equal((await api.enroll({kind:'tasks',revision:1,mutationId:m,confirmed:true})).state,'enrolled');
 assert.deepEqual(f.calls.at(-1),['ai_mobile_workspace_identity_enroll_v2',{p_expected_user:a,p_kind:'tasks',p_revision:1,p_mutation:m}]);
 const n=f.calls.length;assert.equal((await api.mutate({kind:'tasks',revision:1,mutationId:m,operation:{action:'delete',id:id0},confirmed:true})).state,'refresh_required');assert.equal(f.calls.length,n);api.close();
});
test('only explicit stable-id mutation with exact base, no optimistic or automatic retry',async()=>{
 const f=fixture(),api=f.api();await api.read('tasks');
 const base={kind:'tasks',revision:1,mutationId:m,operation:{action:'set_done',id:id1,done:false}};
 assert.equal((await api.mutate(base)).state,'consent_required');assert.equal(f.calls.length,2);
 assert.equal((await api.mutate({...base,operation:{...base.operation,index:1},confirmed:true})).state,'invalid');assert.equal(f.calls.length,2);
 const r=await api.mutate({...base,confirmed:true});assert.deepEqual(r,{state:'saved',revision:2});
 assert.deepEqual(f.calls.at(-1),['ai_mobile_workspace_identity_mutate_v2',{p_expected_user:a,p_kind:'tasks',p_revision:1,p_expected_mutation:m,p_mutation:next,p_operation:{action:'set_done',id:id1,done:false}}]);
 assert.equal((await api.mutate({...base,confirmed:true})).state,'refresh_required');assert.equal(f.calls.length,3);
 await api.read('tasks');f.reply=()=>{throw Error('outcome unknown');};assert.equal((await api.mutate({...base,confirmed:true})).state,'unknown');const n=f.calls.length;
 assert.equal((await api.mutate({...base,confirmed:true})).state,'refresh_required');assert.equal(f.calls.length,n);api.close();
});
test('project create and move exact destination/before stable UUID; no project CRUD or wrong destination',async()=>{
 const f=fixture();let ids=[id2,next];const api=f.api({newId:()=>ids.shift()});await api.read('projects');
 const base={kind:'projects',revision:1,mutationId:m,confirmed:true};
 assert.equal((await api.mutate({...base,operation:{action:'move',id:id0,projectId:'foreign',beforeId:null}})).state,'invalid');
 assert.equal((await api.mutate({...base,operation:{action:'move',id:id0,projectId:'p2',beforeId:id0}})).state,'invalid');
 assert.equal((await api.mutate({...base,operation:{action:'delete_project',id:id0}})).state,'invalid');assert.equal(f.calls.length,2);
 const val={name:'Created',done:false,priority:2,deadline:'2027-01-01'};
 assert.equal((await api.mutate({...base,operation:{action:'create',projectId:'p2',beforeId:id1,value:val}})).state,'saved');
 assert.deepEqual(f.calls.at(-1)[1].p_operation,{action:'create',id:id2,projectId:'p2',beforeId:id1,value:val});
 assert.equal(f.calls.some(([n])=>n==='ai_mobile_workspace_write_v1'),false);api.close();
});
test('account or token switch aborts requests, clears snapshots, and denies late responses',async()=>{
 const f=fixture(),api=f.api();await api.read('tasks');let done,begin;const started=new Promise(r=>begin=r);
 f.reply=()=>{begin();return new Promise(r=>done=r);};
 const pending=api.mutate({kind:'tasks',revision:1,mutationId:m,operation:{action:'delete',id:id0},confirmed:true});
 await started;f.change();done(response({status:'saved',kind:'tasks',revision:2,mutation_id:next,task_id:id0}));assert.equal((await pending).state,'account_changed');
 assert.equal((await api.mutate({kind:'tasks',revision:1,mutationId:m,operation:{action:'delete',id:id0},confirmed:true})).state,'refresh_required');assert.equal(f.calls.length,3);api.close();assert.equal(f.subs.size,0);
});
