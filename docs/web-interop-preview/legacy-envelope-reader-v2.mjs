// Default-disabled read-only candidate. The matching read-only RPCs are installed default-disabled; activation requires separate owner approval.
// No attachment bytes, signed URLs, write/import/delete, model calls or implicit requests.
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ISO=/^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d{1,6}))?(Z|[+-]\d{2}:\d{2})$/;
const str=(v,min,max)=>typeof v==='string'&&Array.from(v).length>=min&&Array.from(v).length<=max;
const exact=(x,k)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).length===k.length&&k.every(y=>Object.hasOwn(x,y));
const date=s=>typeof s==='string'&&ISO.test(s)&&Number.isFinite(Date.parse(s));
const micro=s=>{const m=ISO.exec(s);return BigInt(Date.parse(m[1]+m[3]))*1000n+BigInt((m[2]||'').padEnd(6,'0'));};
const cmp=(a,b)=>micro(a.created_at)<micro(b.created_at)?-1:micro(a.created_at)>micro(b.created_at)?1:a.id.toLowerCase().localeCompare(b.id.toLowerCase());
const freeze=x=>{if(x&&typeof x==='object'){for(const v of Object.values(x))freeze(v);Object.freeze(x);}return x;};
const copy=x=>freeze(JSON.parse(JSON.stringify(x)));
const bounded=x=>{try{return new TextEncoder().encode(JSON.stringify(x)).length<=1000000;}catch{return false;}};
const chat=x=>exact(x,['id','title','model','created_at','updated_at'])&&UUID.test(x.id||'')&&str(x.title,1,200)&&str(x.model,1,120)&&date(x.created_at)&&date(x.updated_at);
const attachment=(x,owner,id)=>{if(!x||typeof x!=='object'||Array.isArray(x)||!str(x.path,1,500)||!str(x.name,1,255)||!str(x.mime,1,150)||!Number.isSafeInteger(x.size)||x.size<1||x.size>10485760)return false;const p=x.path.split('/');return p.length===4&&p[0]===owner&&p[1]==='chat'&&p[2]===id&&!['','.','..'].includes(p[3]);};
const citation=x=>{if(!x||typeof x!=='object'||Array.isArray(x)||!UUID.test(x.source_id||'')||typeof x.label!=='string'||!/^S[1-9][0-9]?$/.test(x.label)||!str(x.url,1,2048))return false;try{const u=new URL(x.url);return u.protocol==='https:'&&!u.username&&!u.password;}catch{return false;}};
export function validLegacyEnvelope(x,owner,id){
 if(!UUID.test(owner||'')||!UUID.test(id||'')||!bounded(x)||!exact(x,['state','version','readOnly','chat','messages'])||x.state!=='ready'||x.version!==2||x.readOnly!==true||!chat(x.chat)||x.chat.id!==id||!Array.isArray(x.messages)||x.messages.length<1||x.messages.length>500)return false;
 const seen=new Set();let prev=null;
 for(const m of x.messages){
  if(!exact(m,['id','chat_id','role','content','created_at','attachments','research_job_id','citations'])||!UUID.test(m.id||'')||seen.has(m.id)||m.chat_id!==id||!['user','assistant'].includes(m.role)||!str(m.content,1,100000)||!date(m.created_at)||!Array.isArray(m.attachments)||m.attachments.length>4||(m.role!=='user'&&m.attachments.length!==0)||!m.attachments.every(y=>attachment(y,owner,id))||new Set(m.attachments.map(y=>y.path)).size!==m.attachments.length||m.attachments.reduce((a,y)=>a+y.size,0)>20971520||!Array.isArray(m.citations)||m.citations.length>60||!(m.research_job_id===null||UUID.test(m.research_job_id||''))||(m.research_job_id===null&&m.citations.length!==0)||!m.citations.every(citation)||prev&&cmp(prev,m)>=0)return false;
  seen.add(m.id);prev=m;
 }return true;
}
function validList(x,after){if(!exact(x,['state','rows','next_after'])||x.state!=='ready'||!Array.isArray(x.rows)||x.rows.length>20||!x.rows.every(chat))return false;let prev=after;for(const r of x.rows){if(prev&&r.id.toLowerCase()<=prev.toLowerCase())return false;prev=r.id;}return x.next_after===null||x.rows.length===20&&x.next_after===x.rows.at(-1).id;}
function baseOrigin(url){const u=new URL(url);if(u.protocol!=='https:'||!/^([a-z0-9]{1,64})[.]supabase[.]co$/.test(u.hostname)||u.port||u.username||u.password||u.pathname!=='/'||u.search||u.hash)throw Error('origin');return u.origin;}
export async function boundedJson(res,max=1100000){
 // CORS-safelisted Content-Length can be the compressed wire length even when Content-Encoding is hidden.
 // Browser fetch yields decoded bytes. Only enforce exact length when identity encoding is explicitly visible.
 const encoding=res.headers.get('content-encoding'),coding=encoding===null?'unknown':encoding.trim().toLowerCase();
 if(!['unknown','identity','gzip','br','deflate'].includes(coding)||!res.body||!(res.headers.get('content-type')||'').toLowerCase().startsWith('application/json'))throw Error('format');
 const declared=res.headers.get('content-length');if(declared!==null&&(!/^\d{1,10}$/.test(declared)||Number(declared)>max+(coding==='identity'?0:65536)))throw Error('size');
 const reader=res.body.getReader(),chunks=[];let n=0;try{for(;;){const r=await reader.read();if(r.done)break;n+=r.value.length;if(n>max){await reader.cancel();throw Error('size');}chunks.push(r.value);}}finally{reader.releaseLock();}
 if(coding==='identity'&&declared!==null&&n!==Number(declared))throw Error('size');
 const bytes=new Uint8Array(n);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.length;}return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));
}
const err=state=>({state});
export function createLegacyEnvelopeReader(client,{enabled=false,baseUrl=client?.supabaseUrl,publishableKey=client?.supabaseKey,fetcher=globalThis.fetch,timeoutMs=60000}={}){
 let epoch=0,closed=false,sub;const pending=new Set();let base=null;try{base=baseOrigin(baseUrl);}catch{}
 function invalidate(){epoch++;for(const c of pending)c.abort();pending.clear();}
 if(enabled===true&&typeof client?.auth?.onAuthStateChange==='function')sub=client.auth.onAuthStateChange(invalidate)?.data?.subscription;
 async function session(){try{const r=await client.auth.getSession(),s=r?.data?.session;if(r?.error||!UUID.test(s?.user?.id||'')||!str(s?.access_token,1,65536))return null;return {id:s.user.id,token:s.access_token};}catch{return null;}}
 async function current(x){if(closed||x.mark!==epoch)return false;const s=await session();return !closed&&x.mark===epoch&&s?.id===x.id&&s?.token===x.token;}
 async function bind(){const mark=epoch,s=await session();if(!s||mark!==epoch||closed)return null;try{const u=await client.auth.getUser(s.token),m=await client.auth.mfa.getAuthenticatorAssuranceLevel(s.token);if(u?.error||m?.error||u?.data?.user?.id!==s.id||!['aal1','aal2'].includes(m?.data?.currentLevel)||(m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2'))return null;const x={...s,mark};return await current(x)?x:null;}catch{return null;}}
 async function call(name,args){if(enabled!==true||closed)return err('not_enabled');if(!base||typeof publishableKey!=='string'||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey))return err('unavailable');
  const mark=epoch,ctl=new AbortController();pending.add(ctl);let timer;
  try{return await Promise.race([(async()=>{const x=await bind();if(!x)return err('denied');if(mark!==epoch||ctl.signal.aborted)return err('account_changed');const res=await fetcher(base+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:publishableKey,Authorization:'Bearer '+x.token,'Content-Type':'application/json',Accept:'application/json'},body:JSON.stringify({p_expected:x.id,...args}),cache:'no-store',credentials:'omit',redirect:'error',signal:ctl.signal});if(res.status===401||res.status===403)return err('denied');if(!res.ok)return err('unavailable');const data=await boundedJson(res);if(ctl.signal.aborted||!(await current(x)))return err('account_changed');if(data?.state!=='ready'){return exact(data,['state'])&&['not_found','unsupported_metadata','unsupported_content','reference_conflict','restore_limit'].includes(data.state)?err(data.state):err('invalid_response');}
   if(name==='ai_legacy_chat_list_v2'&&!validList(data,args.p_after)||name==='ai_legacy_chat_envelope_v2'&&!validLegacyEnvelope(data,x.id,args.p_chat))return err('invalid_response');return {state:'ok',readOnly:true,data:copy(data)};})(),new Promise(resolve=>{timer=setTimeout(()=>{ctl.abort();resolve(err('timeout'));},timeoutMs);})]);}catch{return err(ctl.signal.aborted?'account_changed':'unavailable');}finally{clearTimeout(timer);ctl.abort();pending.delete(ctl);}
 }
 return Object.freeze({list(after=null){if(after!==null&&!UUID.test(after))return Promise.resolve(err('invalid'));return call('ai_legacy_chat_list_v2',{p_after:after});},read(id){if(!UUID.test(id||''))return Promise.resolve(err('invalid'));return call('ai_legacy_chat_envelope_v2',{p_chat:id});},invalidate,close(){closed=true;invalidate();sub?.unsubscribe();}});
}
