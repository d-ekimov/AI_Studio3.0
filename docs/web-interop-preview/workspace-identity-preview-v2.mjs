// Closed stable workspace preview: explicit enrollment and exact stable-UUID task mutations.
// No v1 writes, no automatic enrollment, no local data persistence, no provider/payment calls.
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const KINDS=new Set(['tasks','projects']);
const RPC=Object.freeze({read:'ai_mobile_workspace_identity_read_v2',source:'ai_mobile_workspace_read_v1',enroll:'ai_mobile_workspace_identity_enroll_v2',mutate:'ai_mobile_workspace_identity_mutate_v2'});
const names=new Set(Object.values(RPC));
const MAX=Object.freeze({source:1100000,identity:3200000,mutation:65536});
const uuid=v=>typeof v==='string'&&UUID.test(v);
const exact=(v,k)=>!!v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).length===k.length&&k.every(x=>Object.hasOwn(v,x));
const pos=v=>Number.isSafeInteger(v)&&v>0;
const rev=v=>Number.isSafeInteger(v)&&v>=0;
const text=(v,max,min=0)=>typeof v==='string'&&Array.from(v).length<=max&&Array.from(v.trim()).length>=min;
const freeze=v=>{if(v&&typeof v==='object'){for(const x of Object.values(v))freeze(x);Object.freeze(v);}return v;};
const copy=v=>freeze(JSON.parse(JSON.stringify(v)));
const err=state=>({state});
const bytes=v=>{try{return new TextEncoder().encode(JSON.stringify(v)).length;}catch{return Infinity;}};
function validDate(v){
 if(v===null)return true;
 if(typeof v!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(v)||v.slice(0,4)==='0000')return false;
 const d=new Date(v+'T00:00:00Z');return Number.isFinite(d.getTime())&&d.toISOString().slice(0,10)===v;
}
export function validTaskValue(kind,v){
 if(!KINDS.has(kind)||!exact(v,kind==='tasks'?['name','done']:['name','done','priority','deadline'])||!text(v.name,200,1)||typeof v.done!=='boolean')return false;
 return kind==='tasks'||Number.isInteger(v.priority)&&v.priority>=0&&v.priority<=3&&validDate(v.deadline);
}
export function validWorkspaceV2(kind,p){
 if(!KINDS.has(kind)||bytes(p)>1000000)return false;
 if(kind==='tasks')return exact(p,['names','done'])&&Array.isArray(p.names)&&p.names.length<=10000&&p.names.every(n=>text(n,200,1))&&Array.isArray(p.done)&&p.done.length<=p.names.length&&new Set(p.done).size===p.done.length&&p.done.every(i=>rev(i)&&i<p.names.length);
 if(!Array.isArray(p)||p.length>500)return false;
 const projects=new Set();let count=0;
 for(const x of p){
  if(!exact(x,['id','name','description','notes','instructions','archived','tasks'])||!text(x.id,128,1)||projects.has(x.id)||!text(x.name,200,1)||!['description','notes','instructions'].every(k=>text(x[k],8000))||typeof x.archived!=='boolean'||!Array.isArray(x.tasks)||x.tasks.length>10000||!x.tasks.every(t=>validTaskValue('projects',t)))return false;
  projects.add(x.id);count+=x.tasks.length;if(count>10000)return false;
 }
 return true;
}
const slotKey=(project,slot)=>JSON.stringify([project,slot]);
function groupsFor(kind,p){
 if(kind==='tasks'){const done=new Set(p.done);return [{id:null,name:'Личные задачи',tasks:p.names.map((name,i)=>({name,done:done.has(i)}))}];}
 return p.map(x=>({id:x.id,name:x.name,archived:x.archived,tasks:x.tasks}));
}
export function stableGroups(kind,p,map){
 if(!validWorkspaceV2(kind,p)||!Array.isArray(map)||map.length>10000)return null;
 const groups=groupsFor(kind,p),expected=new Map(),ids=new Set();
 for(const g of groups)for(let i=0;i<g.tasks.length;i++)expected.set(slotKey(g.id,i),null);
 if(map.length!==expected.size)return null;
 for(const m of map){
  if(!exact(m,['project_id','slot','task_id'])||!rev(m.slot)||m.slot>9999||!uuid(m.task_id)||ids.has(m.task_id)||(kind==='tasks'?m.project_id!==null:!text(m.project_id,128,1)))return null;
  const k=slotKey(m.project_id,m.slot);if(!expected.has(k)||expected.get(k)!==null)return null;
  expected.set(k,m.task_id);ids.add(m.task_id);
 }
 const out=groups.map(g=>({...g,tasks:g.tasks.map((value,i)=>({id:expected.get(slotKey(g.id,i)),slot:i,value}))}));
 return out.every(g=>g.tasks.every(t=>uuid(t.id)))?out:null;
}
function identityResult(v,kind){
 if(!v||typeof v!=='object'||Array.isArray(v)||v.kind!==kind)return null;
 if(v.status==='ready')return exact(v,['status','kind','revision','mutation_id','identities'])&&pos(v.revision)&&uuid(v.mutation_id)&&Array.isArray(v.identities)&&v.identities.length<=10000?v:null;
 if(v.status==='not_enrolled')return exact(v,['status','kind','revision','mutation_id'])&&pos(v.revision)&&uuid(v.mutation_id)?v:null;
 if(v.status==='missing')return exact(v,['status','kind','revision'])&&v.revision===0?v:null;
 if(['legacy_conflict','unsupported','conflict'].includes(v.status))return exact(v,['status','kind','revision'])&&rev(v.revision)?v:null;
 return null;
}
function sourceResult(v,kind){
 if(v?.kind!==kind)return null;
 if(v.status==='missing')return exact(v,['status','kind','revision'])&&v.revision===0?v:null;
 return exact(v,['status','kind','revision','payload','mutation_id'])&&v.status==='ready'&&pos(v.revision)&&uuid(v.mutation_id)&&validWorkspaceV2(kind,v.payload)?v:null;
}
function baseOrigin(url){const u=new URL(url);if(u.protocol!=='https:'||!/^([a-z0-9]{1,64})[.]supabase[.]co$/.test(u.hostname)||u.port||u.username||u.password||u.pathname!=='/'||u.search||u.hash)throw Error('origin');return u.origin;}
async function boundedJSON(res,max){
 const raw=res.headers.get('content-encoding'),coding=raw===null?'unknown':raw.trim().toLowerCase();
 if(!['unknown','identity','gzip','br','deflate'].includes(coding)||!res.body||!(res.headers.get('content-type')||'').toLowerCase().startsWith('application/json'))throw Error('format');
 const declared=res.headers.get('content-length');if(declared!==null&&(!/^\d{1,10}$/.test(declared)||Number(declared)>max+(coding==='identity'?0:65536)))throw Error('size');
 const reader=res.body.getReader(),chunks=[];let n=0;try{for(;;){const x=await reader.read();if(x.done)break;n+=x.value.byteLength;if(n>max){await reader.cancel();throw Error('size');}chunks.push(x.value);}}finally{reader.releaseLock();}
 if(coding==='identity'&&declared!==null&&n!==Number(declared))throw Error('size');
 const rawBytes=new Uint8Array(n);let offset=0;for(const x of chunks){rawBytes.set(x,offset);offset+=x.byteLength;}
 return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(rawBytes));
}
function normalizeOperation(kind,op,groups,newId){
 if(!op||typeof op!=='object'||Array.isArray(op)||!Array.isArray(groups))return null;
 const all=new Map();for(const g of groups)for(const t of g.tasks)all.set(t.id,{group:g,task:t});
 const action=op.action;let t;
 if(action==='create'){
  if(!exact(op,['action','projectId','beforeId','value'])||!validTaskValue(kind,op.value))return null;
 }else{
  if(!uuid(op.id)||(t=all.get(op.id))===undefined)return null;
  if(action==='edit'){if(!exact(op,['action','id','value'])||!validTaskValue(kind,op.value))return null;}
  else if(action==='set_done'){if(!exact(op,['action','id','done'])||typeof op.done!=='boolean')return null;}
  else if(action==='delete'){if(!exact(op,['action','id']))return null;}
  else if(action==='move'){if(!exact(op,['action','id','projectId','beforeId']))return null;}
  else return null;
 }
 if(action==='create'||action==='move'){
  const dest=groups.find(g=>g.id===op.projectId);
  if(!dest||(kind==='tasks'?op.projectId!==null:typeof op.projectId!=='string'))return null;
  if(op.beforeId!==null&&(!uuid(op.beforeId)||op.beforeId===op.id||!dest.tasks.some(x=>x.id===op.beforeId)))return null;
 }
 if(action==='create'){
  let id;try{id=newId();}catch{return null;}
  if(!uuid(id)||all.has(id))return null;
  return {action,id,projectId:op.projectId,beforeId:op.beforeId,value:copy(op.value)};
 }
 return copy(op);
}
function mutationResult(v,kind,base,mutation,id){
 if(exact(v,['status','kind','revision','mutation_id','task_id'])&&v.status==='saved'&&v.kind===kind&&v.revision===base+1&&v.mutation_id===mutation&&v.task_id===id)return {state:'saved',revision:v.revision};
 if(exact(v,['status','kind','applied_revision','mutation_id','task_id'])&&v.status==='replayed'&&v.kind===kind&&v.applied_revision===base+1&&v.mutation_id===mutation&&v.task_id===id)return {state:'replayed',revision:v.applied_revision};
 if(v?.kind===kind&&['legacy_conflict','conflict','not_enrolled'].includes(v.status)&&exact(v,['status','kind','revision'])&&rev(v.revision))return {state:v.status,revision:v.revision};
 if(v?.kind===kind&&exact(v,['status','kind'])&&['legacy_conflict','missing','mutation_conflict','task_conflict','not_found','limit','receipt_limit','tombstone_limit','unsupported','invalid'].includes(v.status))return err(v.status);
 if(exact(v,['status'])&&v.status==='invalid')return err('invalid');
 return err('unknown');
}
export function createWorkspaceIdentityPreviewV2(client,{enabled=false,baseUrl=client?.supabaseUrl,publishableKey=client?.supabaseKey,fetcher=globalThis.fetch,timeoutMs=60000,newId=()=>crypto.randomUUID()}={}){
 let epoch=0,closed=false,active=null,cache=null,sub;let base=null;try{base=baseOrigin(baseUrl);}catch{}
 function invalidate(){epoch++;cache=null;active?.ctl.abort();active=null;}
 if(enabled===true&&typeof client?.auth?.onAuthStateChange==='function')sub=client.auth.onAuthStateChange(invalidate)?.data?.subscription;
 async function session(){try{const r=await client.auth.getSession(),s=r?.data?.session;if(r?.error||!uuid(s?.user?.id)||!text(s?.access_token,65536,1))return null;return {id:s.user.id,token:s.access_token};}catch{return null;}}
 async function current(b,ctl){if(closed||b.mark!==epoch||ctl.signal.aborted)return false;const s=await session();return !closed&&b.mark===epoch&&!ctl.signal.aborted&&s?.id===b.id&&s?.token===b.token;}
 async function bind(mark,ctl){const s=await session();if(!s||mark!==epoch||closed||ctl.signal.aborted)return null;try{const u=await client.auth.getUser(s.token),m=await client.auth.mfa.getAuthenticatorAssuranceLevel(s.token);if(u?.error||m?.error||u?.data?.user?.id!==s.id||!['aal1','aal2'].includes(m?.data?.currentLevel)||(m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2'))return null;const b={...s,mark};return await current(b,ctl)?b:null;}catch{return null;}}
 function same(a,b){return a.mark===b.mark&&a.id===b.id&&a.token===b.token;}
 async function scoped(b,ctx,name,args,max,write=false){
  if(!names.has(name)||!(await current(b,ctx.ctl)))return err('account_changed');
  if(ctx.ctl.signal.aborted)return err('account_changed');
  try{
   if(write)ctx.writeSent=true;
   const res=await fetcher(base+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:publishableKey,Authorization:'Bearer '+b.token,'Content-Type':'application/json',Accept:'application/json'},body:JSON.stringify({p_expected_user:b.id,...args}),cache:'no-store',credentials:'omit',redirect:'error',signal:ctx.ctl.signal});
   if(!(await current(b,ctx.ctl)))return err('account_changed');
   if(res.status===401||res.status===403)return err('denied');
   if(!res.ok)return err(write?'unknown':'unavailable');
   let data;try{data=await boundedJSON(res,max);}catch{return err(write?'unknown':'invalid_response');}
   if(!(await current(b,ctx.ctl)))return err('account_changed');
   return {state:'ok',data};
  }catch{return err(ctx.ctl.signal.aborted?'account_changed':write?'unknown':'unavailable');}
 }
 async function run(work){
  if(enabled!==true||closed)return err('not_enabled');
  if(!base||typeof publishableKey!=='string'||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey)||typeof fetcher!=='function')return err('unavailable');
  if(active)return err('busy');
  const ctx={mark:epoch,ctl:new AbortController(),writeSent:false};active=ctx;let timer;
  try{
   return await Promise.race([(async()=>{const b=await bind(ctx.mark,ctx.ctl);if(!b){if(active===ctx)cache=null;return err(ctx.mark!==epoch?'account_changed':'denied');}if(ctx.ctl.signal.aborted)return err('account_changed');return work(b,ctx);})(),new Promise(resolve=>{timer=setTimeout(()=>{ctx.ctl.abort();if(active===ctx)cache=null;resolve(err(ctx.writeSent?'unknown':'timeout'));},Math.max(1,Math.min(60000,timeoutMs)));})]);
  }catch{return err(ctx.writeSent?'unknown':'unavailable');}
  finally{clearTimeout(timer);ctx.ctl.abort();if(active===ctx)active=null;}
 }
 async function read(kind){
  if(enabled!==true||closed)return err('not_enabled');if(!KINDS.has(kind))return err('invalid');if(!active)cache=null;
  return run(async(b,ctx)=>{
   cache=null;
   const a=await scoped(b,ctx,RPC.read,{p_kind:kind},MAX.identity);if(a.state!=='ok')return a;
   const i=identityResult(a.data,kind);if(!i)return err('invalid_response');
   if(!['ready','not_enrolled'].includes(i.status))return {state:i.status,kind,revision:i.revision};
   const r=await scoped(b,ctx,RPC.source,{p_kind:kind},MAX.source);if(r.state!=='ok')return r;
   const s=sourceResult(r.data,kind);if(!s)return err('invalid_response');
   if(s.status!=='ready'||s.revision!==i.revision||s.mutation_id!==i.mutation_id)return err('refresh_required');
   if(!(await current(b,ctx.ctl)))return err('account_changed');
   if(i.status==='not_enrolled'){
    const count=groupsFor(kind,s.payload).reduce((a,g)=>a+g.tasks.length,0);
    cache={binding:b,state:'not_enrolled',kind,revision:s.revision,mutationId:s.mutation_id,payload:copy(s.payload)};
    return {state:'not_enrolled',kind,revision:s.revision,mutationId:s.mutation_id,taskCount:count};
   }
   const groups=stableGroups(kind,s.payload,i.identities);if(!groups)return err('invalid_response');
   cache={binding:b,state:'ready',kind,revision:s.revision,mutationId:s.mutation_id,payload:copy(s.payload),groups:copy(groups)};
   return {state:'ready',kind,revision:s.revision,mutationId:s.mutation_id,groups:copy(groups)};
  });
 }
 function eligible(kind,revision,mutationId,state){const c=cache;return c?.state===state&&c.kind===kind&&c.revision===revision&&c.mutationId===mutationId?c:null;}
 async function enroll({kind,revision,mutationId,confirmed=false}={}){
  if(enabled!==true||closed)return err('not_enabled');if(confirmed!==true)return err('consent_required');
  if(!KINDS.has(kind)||!pos(revision)||!uuid(mutationId))return err('invalid');
  return run(async(b,ctx)=>{
   const c=eligible(kind,revision,mutationId,'not_enrolled');if(!c||!same(c.binding,b)){cache=null;return err('refresh_required');}
   cache=null;
   const r=await scoped(b,ctx,RPC.enroll,{p_kind:kind,p_revision:revision,p_mutation:mutationId},MAX.identity,true);if(r.state!=='ok')return r;
   const i=identityResult(r.data,kind);if(!i)return err('unknown');
   if(i.status!=='ready')return {state:i.status,revision:i.revision};
   if(i.revision!==revision||i.mutation_id!==mutationId||!stableGroups(kind,c.payload,i.identities))return err('unknown');
   return {state:'enrolled',revision};
  });
 }
 async function mutate({kind,revision,mutationId,operation,confirmed=false}={}){
  if(enabled!==true||closed)return err('not_enabled');if(confirmed!==true)return err('consent_required');
  if(!KINDS.has(kind)||!pos(revision)||revision>=Number.MAX_SAFE_INTEGER||!uuid(mutationId))return err('invalid');
  return run(async(b,ctx)=>{
   const c=eligible(kind,revision,mutationId,'ready');if(!c||!same(c.binding,b)){cache=null;return err('refresh_required');}
   const op=normalizeOperation(kind,operation,c.groups,newId);if(!op||bytes(op)>4096)return err('invalid');
   let mutation;try{mutation=newId();}catch{return err('invalid');}
   if(!uuid(mutation)||mutation===mutationId||mutation===op.id)return err('invalid');
   // Consume this exact base before sending; unknown result always requires a fresh read, never retry or v1 fallback.
   cache=null;
   const r=await scoped(b,ctx,RPC.mutate,{p_kind:kind,p_revision:revision,p_expected_mutation:mutationId,p_mutation:mutation,p_operation:op},MAX.mutation,true);if(r.state!=='ok')return r;
   return mutationResult(r.data,kind,revision,mutation,op.id);
  });
 }
 return Object.freeze({read,enroll,mutate,invalidate,close(){if(closed)return;closed=true;invalidate();sub?.unsubscribe();}});
}
