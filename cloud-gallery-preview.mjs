// Web cloud gallery candidate; not linked in production, no direct provider URL or Storage access.
const OWNER=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const TASK=/^[0-9a-f]{32}$/;
const LIMIT={image:10485760,video:48000000,audio:20971520};
const TYPES={image:['image/png','image/jpeg','image/webp'],video:['video/mp4'],audio:['audio/mpeg']};
const exact=(x,ks)=>x!==null&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).length===ks.length&&ks.every(k=>Object.hasOwn(x,k));
const invalid=()=>{throw Error('invalid');};
const index=x=>Number.isInteger(x)&&x>=0&&x<=7;
function micros(x){
 if(typeof x!=='string')return null;
 const m=/^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d{1,6}))?(Z|[+-]\d{2}:\d{2})$/.exec(x);
 if(!m)return null;const ms=Date.parse(m[1]+m[3]);if(!Number.isFinite(ms))return null;
 return BigInt(ms)*1000n+BigInt((m[2]||'').padEnd(6,'0'));
}
const stamp=x=>micros(x)!==null;
const cursor=x=>exact(x,['taskId','index','createdAt'])&&TASK.test(x.taskId||'')&&index(x.index)&&stamp(x.createdAt);
const earlier=(a,b)=>micros(a.createdAt)<micros(b.createdAt)||micros(a.createdAt)===micros(b.createdAt)&&(a.taskId<b.taskId||a.taskId===b.taskId&&a.index<b.index);
function item(x){return exact(x,['taskId','index','kind','bytes','mime','createdAt','model','mode','reportedProviderCost','userChargeMinor'])&&TASK.test(x.taskId||'')&&index(x.index)&&stamp(x.createdAt)&&Object.hasOwn(LIMIT,x.kind)&&Number.isSafeInteger(x.bytes)&&x.bytes>=12&&x.bytes<=LIMIT[x.kind]&&TYPES[x.kind].includes(x.mime)&&typeof x.model==='string'&&x.model.length<=100&&typeof x.mode==='string'&&x.mode.length<=100&&x.userChargeMinor===null&&(x.reportedProviderCost===null||typeof x.reportedProviderCost==='string'&&/^\d{1,12}(\.\d{1,12})?$/.test(x.reportedProviderCost));}
function page(x,limit,before){
 if(!exact(x,['state','rows','next'])||x.state!=='ok'||!Array.isArray(x.rows)||x.rows.length>limit)invalid();
 let prev=before;const ids=new Set();
 for(const r of x.rows){if(!item(r)||ids.has(r.taskId+':'+r.index)||prev&&!earlier(r,prev))invalid();ids.add(r.taskId+':'+r.index);prev=r;}
 if(x.next!==null&&(!cursor(x.next)||x.rows.length!==limit||!prev||x.next.taskId!==prev.taskId||x.next.index!==prev.index||x.next.createdAt!==prev.createdAt))invalid();
 return Object.freeze({state:'ok',rows:Object.freeze(x.rows.map(r=>Object.freeze({...r}))),next:x.next?Object.freeze({...x.next}):null});
}
function signature(x,b){
 const starts=(a,o=0)=>a.every((v,i)=>b[o+i]===v);
 if(x.mime==='image/png')return starts([137,80,78,71,13,10,26,10]);
 if(x.mime==='image/jpeg')return starts([255,216,255]);
 if(x.mime==='image/webp')return starts([82,73,70,70])&&starts([87,69,66,80],8);
 if(x.mime==='video/mp4')return starts([102,116,121,112],4);
 if(x.mime==='audio/mpeg')return starts([73,68,51])||b[0]===255&&(b[1]&224)===224;
 return false;
}
export function createWebCloudGalleryPreview(client,{enabled=false,writeEnabled=true,syncV2=false,baseUrl,publishableKey,fetcher=fetch,createUrl=URL.createObjectURL,revokeUrl=URL.revokeObjectURL}={}){
 let url=null;try{const u=new URL(baseUrl);if(u.protocol==='https:'&&/^[a-z0-9]+\.supabase\.co$/.test(u.hostname)&&u.pathname==='/'&&!u.username&&!u.password&&!u.port&&!u.search&&!u.hash)url=u.origin+'/functions/v1/ai-studio-gallery-preview';}catch{}
 let epoch=0;const activeUrls=new Set();
 function invalidate(){epoch++;for(const u of activeUrls)revokeUrl(u);activeUrls.clear();}
 function release(u){if(activeUrls.delete(u))revokeUrl(u);}
 let subscription=null,closed=false;
 if(enabled===true&&typeof client?.auth?.onAuthStateChange==='function'){subscription=client.auth.onAuthStateChange(()=>invalidate())?.data?.subscription||null;}
 function close(){closed=true;invalidate();subscription?.unsubscribe();subscription=null;}
 async function identity(){
  try{
   const u=await client.auth.getUser(),s=await client.auth.getSession(),m=await client.auth.mfa.getAuthenticatorAssuranceLevel(),id=u?.data?.user?.id,session=s?.data?.session;
   if(u?.error||s?.error||m?.error||!OWNER.test(id||'')||session?.user?.id!==id||typeof session.access_token!=='string'||!session.access_token||!['aal1','aal2'].includes(m?.data?.currentLevel)||(m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2'))return null;
   return {id,token:session.access_token};
  }catch{return null;}
 }
 async function start(){if(closed||enabled!==true||!url||typeof publishableKey!=='string'||!publishableKey)return null;const mark=epoch,b=await identity();return b&&mark===epoch?{...b,mark}:null;}
 async function current(b){if(b.mark!==epoch)return false;const now=await identity();return b.mark===epoch&&now?.id===b.id&&now?.token===b.token;}
 async function send(b,payload,max,target='gallery'){
  if(!(await current(b)))return {state:'account_changed'};
  try{
   const targets={gallery:syncV2?url.replace('/functions/v1/ai-studio-gallery-preview','/functions/v1/ai-studio-gallery-sync'):url,existing:url.replace('/functions/v1/ai-studio-gallery-preview','/functions/v1/genapi'),capability:url.replace('/functions/v1/ai-studio-gallery-preview','/rest/v1/rpc/ai_gallery_sync_capability_v2'),list:url.replace('/functions/v1/ai-studio-gallery-preview','/rest/v1/rpc/ai_gallery_list_v2'),eligible:url.replace('/functions/v1/ai-studio-gallery-preview','/rest/v1/rpc/ai_gallery_eligible_v2'),archive:url.replace('/functions/v1/ai-studio-gallery-preview','/rest/v1/rpc/ai_gallery_archive_status_v2')};if(!Object.hasOwn(targets,target))invalid();const r=await fetcher(targets[target],{method:'POST',headers:{apikey:publishableKey,Authorization:'Bearer '+b.token,'Content-Type':'application/json','Cache-Control':'no-store'},body:JSON.stringify(payload),credentials:'omit',redirect:'error',cache:'no-store',signal:AbortSignal.timeout(45000)});
   if(!(await current(b)))return {state:'account_changed'};
   const bound=r.ok?max:65536,len=r.headers.get('content-length'),coding=(r.headers.get('content-encoding')||'identity').trim().toLowerCase();
   // Browser fetch exposes decoded bytes; Content-Length is wire size for encoded bodies.
   const encoded=['gzip','br','deflate'].includes(coding),wireBound=encoded?bound+65536:bound;
   if(!encoded&&coding!=='identity'||len!==null&&(!/^\d{1,10}$/.test(len)||Number(len)>wireBound)||!r.body)invalid();
   const read=r.body.getReader(),chunks=[];let total=0;
   try{for(;;){const {done,value}=await read.read();if(done)break;if(b.mark!==epoch||total+value.length>bound)invalid();chunks.push(value);total+=value.length;}}
   catch(e){await read.cancel().catch(()=>{});throw e;}finally{read.releaseLock();}
   if(!(await current(b)))return {state:'account_changed'};
   if(!encoded&&len!==null&&total!==Number(len))invalid();
   const bytes=new Uint8Array(total);let i=0;for(const c of chunks){bytes.set(c,i);i+=c.length;}
   return {state:'ok',status:r.status,headers:r.headers,bytes};
  }catch{return {state:b.mark!==epoch?'account_changed':'unknown'};}
 }
 function parse(r){try{return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(r.bytes));}catch{return null;}}
 async function capabilityFor(b){
  if(!syncV2)return {state:'ok',enabled:true,writeEnabled:writeEnabled===true};
  const r=await send(b,{p_expected:b.id},65536,'capability');if(r.state!=='ok')return r;if(r.status!==200)return {state:r.status===403?'denied':'unavailable'};
  const x=parse(r);if(!exact(x,['version','enabled','writeEnabled'])||x.version!==2||typeof x.enabled!=='boolean'||typeof x.writeEnabled!=='boolean'||x.writeEnabled&&!x.enabled)return {state:'invalid_response'};
  return {state:'ok',enabled:x.enabled,writeEnabled:writeEnabled===true&&x.writeEnabled};
 }
 async function capability(){const b=await start();if(!b)return {state:enabled?'denied':'not_enabled'};return capabilityFor(b);}
 const pageArgs=(b,limit,before)=>({p_expected:b.id,p_limit:limit,p_before_time:before?.createdAt??null,p_before_task:before?.taskId??null,p_before_index:before?.index??null});
 function eligiblePage(x,limit,before){
  if(!exact(x,['state','items','next'])||x.state!=='ok'||!Array.isArray(x.items)||x.items.length>limit)invalid();let prev=before;const ids=new Set();
  for(const z of x.items){if(!exact(z,['taskId','index','kind','model','mode','createdAt','state'])||!TASK.test(z.taskId||'')||!index(z.index)||!stamp(z.createdAt)||!Object.hasOwn(LIMIT,z.kind)||typeof z.model!=='string'||z.model.length>100||typeof z.mode!=='string'||z.mode.length>100||!['eligible','pending_import','review_required','deleting'].includes(z.state)||ids.has(z.taskId+':'+z.index)||prev&&!earlier(z,prev))invalid();ids.add(z.taskId+':'+z.index);prev=z;}
  if(x.next!==null&&(!cursor(x.next)||x.items.length!==limit||!prev||x.next.taskId!==prev.taskId||x.next.index!==prev.index||x.next.createdAt!==prev.createdAt))invalid();
  return {state:'ok',items:Object.freeze(x.items.map(z=>Object.freeze({...z}))),next:x.next?Object.freeze({...x.next}):null};
 }
 async function archiveStatus(taskId){
  if(!syncV2||!TASK.test(taskId||''))return {state:'invalid'};
  const b=await start();if(!b)return {state:'denied'};const cap=await capabilityFor(b);if(cap.enabled!==true)return {state:'denied'};
  const r=await send(b,{p_expected:b.id,p_task:taskId},65536,'archive');if(r.state!=='ok')return r;if(r.status!==200)return {state:'unavailable'};
  const x=parse(r);if(x?.state==='not_found')return {state:'not_found'};if(!exact(x,['state','items'])||!['clear','cleanup_required'].includes(x.state)||!Array.isArray(x.items)||x.items.length>8||x.items.some(i=>!exact(i,['index','state'])||!index(i.index)||!['fetching','ready','review_required','deleting','deleted'].includes(i.state)))return {state:'invalid_response'};return x;
 }
 async function list({limit=20,before=null}={}){
  if(!Number.isInteger(limit)||limit<1||limit>50||before!==null&&!cursor(before))return {state:'invalid'};
  const b=await start();if(!b)return {state:enabled?'denied':'not_enabled'};
  const cap=await capabilityFor(b);if(cap.enabled!==true)return {state:cap.state==='ok'?'not_enabled':cap.state};
  const r=await (syncV2?send(b,pageArgs(b,limit,before),262144,'list'):send(b,{action:'list',limit,cursor:before},262144));
  if(r.state!=='ok')return r;if(r.status!==200)return {state:r.status===403?'denied':'unavailable'};
  try{const result=page(parse(r),limit,before);if(syncV2&&result.rows.some(x=>x.reportedProviderCost!==null||x.userChargeMinor!==null))invalid();return result;}catch{return {state:'invalid_response'};}
 }
 async function existing({before=null}={}){
  if(writeEnabled!==true)return {state:'read_only'};
  if(before!==null&&(syncV2?!cursor(before):!stamp(before)))return {state:'invalid'};
  const b=await start();if(!b)return {state:enabled?'denied':'not_enabled'};
  const cap=await capabilityFor(b);if(cap.writeEnabled!==true)return {state:cap.state==='ok'?'read_only':cap.state};
  if(syncV2){const r=await send(b,pageArgs(b,20,before),262144,'eligible');if(r.state!=='ok')return r;if(r.status!==200)return {state:'unavailable'};try{return eligiblePage(parse(r),20,before);}catch{return {state:'invalid_response'};}}
  const r=await send(b,{action:'media-task-list',...(before===null?{}:{before})},262144,'existing');
  if(r.state!=='ok')return r;if(r.status!==200)return {state:r.status===403?'denied':'unavailable'};
  const x=parse(r);
  if(!exact(x,['jobs','nextBefore'])||!Array.isArray(x.jobs)||x.jobs.length>5||(x.nextBefore!==null&&(!stamp(x.nextBefore)||x.jobs.length!==5)))return {state:'invalid_response'};
  const items=[],ids=new Set();
  for(const j of x.jobs){
   if(!j||!TASK.test(j.id||'')||ids.has(j.id)||!Object.hasOwn(LIMIT,j.kind)||typeof j.modelId!=='string'||j.modelId.length>100||!Number.isSafeInteger(j.createdAt)||typeof j.status!=='string'||!Array.isArray(j.urls)||j.urls.length>8)return {state:'invalid_response'};
   ids.add(j.id);
   if(j.status!=='success')continue;
   for(let i=0;i<j.urls.length;i++){if(typeof j.urls[i]!=='string'||j.urls[i].length>8192)return {state:'invalid_response'};items.push(Object.freeze({taskId:j.id,index:i,kind:j.kind,model:j.modelId,createdAt:j.createdAt}));}
  }
  return {state:'ok',items:Object.freeze(items),next:x.nextBefore};
 }
 async function mutate(action,taskId,i,confirmed=false){
  if(writeEnabled!==true)return {state:'read_only'};
  if(!TASK.test(taskId||'')||!index(i)||action==='remove'&&confirmed!==true)return {state:action==='remove'?'consent_required':'invalid'};
  const b=await start();if(!b)return {state:enabled?'denied':'not_enabled'};
  const cap=await capabilityFor(b);if(cap.writeEnabled!==true)return {state:cap.state==='ok'?'read_only':cap.state};
  const r=await send(b,{action,taskId,index:i,...(action==='remove'?{confirmed:true}:{})},65536);
  if(r.state!=='ok')return r;
  const x=parse(r);if(!exact(x,['state']))return {state:'unknown'};
  if(r.status===200&&['ready','identical_ready','not_claimed','deleted'].includes(x.state)||r.status===409&&['review_required','pending_import','cleanup_required','deleting'].includes(x.state))return {state:x.state};
  return {state:r.status===403?'denied':'unknown'};
 }
 async function open(itemInfo){
  if(!item(itemInfo))return {state:'invalid'};
  const b=await start();if(!b)return {state:enabled?'denied':'not_enabled'};
  const cap=await capabilityFor(b);if(cap.enabled!==true)return {state:'denied'};
  const r=await send(b,{action:'read',taskId:itemInfo.taskId,index:itemInfo.index},itemInfo.bytes);
  if(r.state!=='ok')return r;if(r.status!==200)return {state:r.status===403?'denied':'unavailable'};
  if(r.bytes.length!==itemInfo.bytes||!signature(itemInfo,r.bytes)||r.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!==itemInfo.mime||!r.headers.get('cache-control')?.toLowerCase().includes('no-store')||r.headers.get('x-content-type-options')?.toLowerCase()!=='nosniff')return {state:'invalid_response'};
  if(!(await current(b)))return {state:'account_changed'};
  const objectUrl=createUrl(new Blob([r.bytes],{type:itemInfo.mime}));activeUrls.add(objectUrl);
  return {state:'ok',objectUrl,mime:itemInfo.mime,release:()=>release(objectUrl)};
 }
 return Object.freeze({capability,list,existing,archiveStatus,materialize:(t,i)=>mutate('materialize',t,i),remove:(t,i,confirmed)=>mutate('remove',t,i,confirmed),open,invalidate,release,close});
}
