// Read-only compatibility candidate. Not wired to the live website. No write/import/delete/paid routes.
const uid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const rid=/^[A-Za-z0-9._:-]{1,128}$/;
const model=/^[a-z0-9][a-z0-9-]{0,80}$/;
const kinds=new Set(['projects','tasks','templates']);
const exact=(v,ks)=>v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).length===ks.length&&ks.every(k=>Object.hasOwn(v,k));
const str=(v,max,min=0)=>typeof v==='string'&&Array.from(v).length<=max&&(min===0||Array.from(v.replace(/^ +| +$/g,'')).length>=min);
const pos=v=>Number.isSafeInteger(v)&&v>0;
const bounded=v=>{try{return new TextEncoder().encode(JSON.stringify(v)).length<=1000000;}catch{return false;}};
const frozen=v=>{if(v&&typeof v==='object'){for(const k of Object.keys(v))frozen(v[k]);Object.freeze(v);}return v;};
const copy=v=>frozen(JSON.parse(JSON.stringify(v)));
const err=(state)=>({state});
function chatPayload(v,user,id){
 if(!bounded(v)||!exact(v,['title','model','model_id','messages','roles','pinned','archived','uncertain','error','attachments'])||!str(v.title,200,1)||!str(v.model,120,1)||typeof v.model_id!=='string'||!model.test(v.model_id)||!['pinned','archived','uncertain'].every(k=>typeof v[k]==='boolean')||(v.error!==null&&!str(v.error,120,1))||!Array.isArray(v.messages)||v.messages.length<1||v.messages.length>1000||!v.messages.every(x=>str(x,100000,1))||!Array.isArray(v.roles)||v.roles.length!==v.messages.length||!v.roles.every(x=>x==='user'||x==='assistant')||!Array.isArray(v.attachments)||v.attachments.length>4)return false;
 if(v.attachments.length&&!uid.test(id))return false;
 return v.attachments.every(f=>{if(!exact(f,['path','name','mime','size'])||!str(f.path,300,1)||!str(f.name,255,1)||!str(f.mime,150,1)||!Number.isSafeInteger(f.size)||f.size<0)return false;const parts=f.path.split('/');return parts.length===4&&parts[0]===user&&parts[1]==='chat'&&parts[2]===id&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.[a-z0-9]{2,5}$/.test(parts[3]);});
}
function validWorkspace(kind,v){
 if(!bounded(v))return false;
 if(kind==='projects'){
  if(!Array.isArray(v)||v.length>500)return false;
  const ids=new Set();
  return v.every(p=>{if(!exact(p,['id','name','description','notes','instructions','archived','tasks'])||!str(p.id,128,1)||ids.has(p.id)||!str(p.name,200,1)||!['description','notes','instructions'].every(k=>str(p[k],8000))||typeof p.archived!=='boolean'||!Array.isArray(p.tasks)||p.tasks.length>10000)return false;ids.add(p.id);return p.tasks.every(t=>exact(t,['name','done','priority','deadline'])&&str(t.name,200,1)&&typeof t.done==='boolean'&&Number.isInteger(t.priority)&&t.priority>=0&&t.priority<=3&&(t.deadline===null||typeof t.deadline==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(t.deadline)));});
 }
 if(kind==='tasks')return exact(v,['names','done'])&&Array.isArray(v.names)&&v.names.length<=10000&&v.names.every(n=>str(n,200,1))&&Array.isArray(v.done)&&v.done.length<=v.names.length&&new Set(v.done).size===v.done.length&&v.done.every(i=>Number.isSafeInteger(i)&&i>=0&&i<v.names.length);
 if(kind==='templates'){
  if(!Array.isArray(v)||v.length>50)return false;
  const ids=new Set();
  return v.every(p=>{if(!exact(p,['modelId','name','role','tone','instructions','length','avatar'])||typeof p.modelId!=='string'||!model.test(p.modelId)||!str(p.name,80,1)||!str(p.role,120)||!str(p.tone,120)||!str(p.instructions,12000)||!['short','medium','long'].includes(p.length)||!['model','person','star','robot'].includes(p.avatar))return false;const id=p.modelId+':'+p.name;if(ids.has(id))return false;ids.add(id);return true;});
 }
 return false;
}
export function createCloudReadPreview(client,{enabled=false}={}){
 let epoch=0;
 function invalidate(){epoch++;}
 async function bind(){
  try{
   const verified=await client.auth.getUser();const user=verified?.data?.user;
   const sessionResult=await client.auth.getSession(),session=sessionResult?.data?.session;
   if(verified?.error||sessionResult?.error||!user||!uid.test(user.id)||!session||session.user?.id!==user.id||typeof session.access_token!=='string'||!session.access_token)return null;
   const mfa=await client.auth.mfa.getAuthenticatorAssuranceLevel();
   if(mfa?.error||!mfa?.data||!['aal1','aal2'].includes(mfa.data.currentLevel)||(mfa.data.nextLevel==='aal2'&&mfa.data.currentLevel!=='aal2'))return null;
   return {id:user.id,token:session.access_token};
  }catch{return null;}
 }
 async function start(){
  if(enabled!==true)return null;
  const mark=epoch,account=await bind();
  if(!account||mark!==epoch)return null;
  return {mark,account};
 }
 async function current(b){if(b.mark!==epoch)return false;const a=await bind();return b.mark===epoch&&a?.id===b.account.id&&a?.token===b.account.token;}
 async function scoped(b,name,args){
  if(!(await current(b)))return err('account_changed');
  try{
   const r=await client.rpc(name,{p_expected_user:b.account.id,...args});
   if(!(await current(b)))return err('account_changed');
   if(r?.error)return err(r.error.code==='42501'?'denied':'unavailable');
   return {state:'ok',data:r?.data};
  }catch{return err('unavailable');}
 }
 async function listChats({after=null,maxPages=20}={}){
  if(enabled!==true)return err('not_enabled');
  if((after!==null&&(typeof after!=='string'||!rid.test(after)))||!Number.isSafeInteger(maxPages)||maxPages<1||maxPages>20)return err('invalid');
  const b=await start();if(!b)return err('denied');
  const ids=new Set(),rows=[],tombstones=[];let cursor=after;
  for(let page=0;page<maxPages;page++){
   const r=await scoped(b,'ai_mobile_chat_cloud_list_v1',{p_after:cursor});if(r.state!=='ok')return r;
   const d=r.data;if(!exact(d,['rows','next_after'])||!Array.isArray(d.rows)||d.rows.length>5||(d.next_after!==null&&(typeof d.next_after!=='string'||!rid.test(d.next_after)||d.rows.length!==5||d.next_after!==d.rows.at(-1)?.id||d.next_after===cursor)))return err('invalid_response');
   if(d.rows.length===5&&d.next_after===null)return err('invalid_response');
   for(const x of d.rows){
    if(!exact(x,['id','revision','deleted','deleting','payload','updated_at'])||typeof x.id!=='string'||!rid.test(x.id)||x.id===cursor||ids.has(x.id)||!pos(x.revision)||typeof x.deleted!=='boolean'||typeof x.deleting!=='boolean'||(x.deleted&&x.deleting)||typeof x.updated_at!=='string'||!Number.isFinite(Date.parse(x.updated_at)))return err('invalid_response');
    ids.add(x.id);
    if(x.deleted||x.deleting){if(x.payload!==null)return err('invalid_response');tombstones.push({id:x.id,revision:x.revision,pending:x.deleting});}
    else{if(!chatPayload(x.payload,b.account.id,x.id))return err('invalid_response');rows.push(copy(x));}
   }
   cursor=d.next_after;if(cursor===null)break;
  }
  if(!(await current(b)))return err('account_changed');
  return {state:'ok',readOnly:true,rows:copy(rows),tombstones:copy(tombstones),nextAfter:cursor};
 }
 async function readWorkspace(kind){
  if(enabled!==true)return err('not_enabled');
  if(!kinds.has(kind))return err('invalid');
  const b=await start();if(!b)return err('denied');
  const r=await scoped(b,'ai_mobile_workspace_read_v1',{p_kind:kind});if(r.state!=='ok')return r;
  const v=r.data;
  if(exact(v,['status','kind','revision'])&&v.status==='missing'&&v.kind===kind&&v.revision===0)return {state:'missing',readOnly:true,kind,revision:0};
  if(!exact(v,['status','kind','revision','payload','mutation_id'])||v.status!=='ready'||v.kind!==kind||!pos(v.revision)||typeof v.mutation_id!=='string'||!uid.test(v.mutation_id)||!validWorkspace(kind,v.payload))return err('invalid_response');
  if(!(await current(b)))return err('account_changed');
  return {state:'ok',readOnly:true,kind,revision:v.revision,mutationId:v.mutation_id,payload:copy(v.payload)};
 }
 return Object.freeze({listChats,readWorkspace,invalidate});
}
