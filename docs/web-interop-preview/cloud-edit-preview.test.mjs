import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudReadPreview} from './cloud-read-preview.mjs';
const a='10000000-0000-4000-8000-000000000001',b='10000000-0000-4000-8000-000000000002',id='20000000-0000-4000-8000-000000000001',mut='30000000-0000-4000-8000-000000000001',next='30000000-0000-4000-8000-000000000002';
const payload={title:'Исходный',model:'Test',model_id:'grok-3',messages:['Привет','Ответ'],roles:['user','assistant'],pinned:false,archived:false,uncertain:false,error:null,attachments:[]};
const fixture=()=>{const f={calls:[],user:a,token:'fake',reply:null};
 f.auth={getUser:async()=>({data:{user:{id:f.user}}}),getSession:async()=>({data:{session:{user:{id:f.user},access_token:f.token}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1',nextLevel:'aal1'}})}};
 f.rpc=async(name,args)=>{f.calls.push([name,args]);if(f.reply)return f.reply(name,args);if(name.endsWith('list_v1'))return {data:{rows:[{id,revision:4,deleted:false,deleting:false,payload,updated_at:'2026-12-28T00:00:00Z'}],next_after:null}};
 if(name.endsWith('workspace_read_v1'))return {data:{status:'ready',kind:'tasks',revision:2,mutation_id:mut,payload:{names:['T','T'],done:[]}}};
 if(name.endsWith('chat_cloud_write_v1'))return {data:{status:'saved',revision:5}};
 if(name.endsWith('workspace_write_v1'))return {data:{status:'saved',kind:args.p_kind,revision:3,payload:args.p_payload,mutation_id:args.p_mutation}};
 };
 return f;
};
test('edit gate separately disabled; no edit method on default read adapter',async()=>{const f=fixture(),c=createCloudReadPreview(f,{enabled:true});assert.equal(c.editChatMetadata,undefined);assert.equal(c.setTaskDone,undefined);assert.equal(f.calls.length,0);});
test('explicit own chat metadata CAS preserves original model, messages, attachments; no delete',async()=>{
 const f=fixture(),c=createCloudReadPreview(f,{enabled:true,editEnabled:true});
 assert.equal((await c.editChatMetadata(id,4,{title:'Новый'})).state,'consent_required');assert.equal(f.calls.length,0);
 assert.equal((await c.editChatMetadata(id,4,{title:'Новый'},{confirmed:true})).state,'refresh_required');
 await c.listChats();
 assert.equal((await c.editChatMetadata(id,4,{messages:['fake']},{confirmed:true})).state,'invalid');
 const r=await c.editChatMetadata(id,4,{title:'Новый',pinned:true},{confirmed:true});assert.equal(r.state,'saved');
 const [name,args]=f.calls.at(-1);assert.equal(name,'ai_mobile_chat_cloud_write_v1');assert.equal(args.p_expected_user,a);assert.equal(args.p_revision,4);assert.equal(args.p_deleted,false);assert.deepEqual(args.p_payload,{...payload,title:'Новый',pinned:true});
 assert.equal((await c.editChatMetadata(id,4,{title:'Ещё'},{confirmed:true})).state,'refresh_required');assert.equal(f.calls.length,2);
});
test('account change, stale revision, conflict and unknown forbid automatic replay',async()=>{
 for(const mode of ['switch','revision','unknown','conflict']){
  const f=fixture(),c=createCloudReadPreview(f,{enabled:true,editEnabled:true});await c.listChats();
  if(mode==='switch')f.user=b;
  if(mode==='unknown')f.reply=()=>{throw Error('lost');};
  if(mode==='conflict')f.reply=()=>({data:{status:'conflict',revision:5}});
  const r=await c.editChatMetadata(id,mode==='revision'?3:4,{pinned:true},{confirmed:true});
  assert.equal(r.state,mode==='switch'||mode==='revision'?'refresh_required':mode==='unknown'?'unknown':'conflict');
  if(['unknown','conflict'].includes(mode)){assert.equal((await c.editChatMetadata(id,4,{pinned:true},{confirmed:true})).state,'refresh_required');assert.equal(f.calls.length,2);}else assert.equal(f.calls.length,1);
 }
});
test('workspace task edit uses exact index and stable mutation UUID, repeated names remain distinct',async()=>{
 const f=fixture(),c=createCloudReadPreview(f,{enabled:true,editEnabled:true,newMutation:()=>next});
 await c.readWorkspace('tasks');
 assert.equal((await c.setTaskDone({kind:'tasks',revision:2,index:1,done:true})).state,'consent_required');assert.equal(f.calls.length,1);
 const r=await c.setTaskDone({kind:'tasks',revision:2,index:1,done:true,confirmed:true});assert.equal(r.state,'saved');
 const [name,args]=f.calls.at(-1);assert.equal(name,'ai_mobile_workspace_write_v1');assert.equal(args.p_expected_user,a);assert.equal(args.p_revision,2);assert.equal(args.p_mutation,next);assert.deepEqual(args.p_payload,{names:['T','T'],done:[1]});
 assert.equal((await c.setTaskDone({kind:'tasks',revision:2,index:0,done:true,confirmed:true})).state,'refresh_required');assert.equal(f.calls.length,2);
});
test('workspace lost or foreign response never changes local state and must re-read',async()=>{
 const f=fixture(),c=createCloudReadPreview(f,{enabled:true,editEnabled:true,newMutation:()=>next});await c.readWorkspace('tasks');
 f.reply=()=>({data:{status:'saved',kind:'tasks',revision:3,mutation_id:next,payload:{names:['wrong'],done:[]}}});
 assert.equal((await c.setTaskDone({kind:'tasks',revision:2,index:1,done:true,confirmed:true})).state,'unknown');
 assert.equal((await c.setTaskDone({kind:'tasks',revision:2,index:1,done:true,confirmed:true})).state,'refresh_required');assert.equal(f.calls.length,2);
});
