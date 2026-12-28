// Closed read-only panel adapter candidate. Never forwards arbitrary RPCs, writes or provider generations.
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const CUR=/^[A-Z]{3}$/;
const RID=/^[A-Za-z0-9._:-]{1,128}$/;
const TIME=/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$/;
const exact=(v,ks)=>v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).length===ks.length&&ks.every(k=>Object.hasOwn(v,k));
const error=code=>({error:{code}});
export async function panelSession(client){try{const r=await client.auth.getSession(),s=r?.data?.session;return !r?.error&&UUID.test(s?.user?.id||'')&&typeof s.access_token==='string'&&s.access_token.length>0&&s.access_token.length<=65536?{id:s.user.id,token:s.access_token}:null;}catch{return null;}}
export async function samePanelBinding(client,b){const n=await panelSession(client);return n?.id===b?.id&&n?.token===b?.token&&typeof n?.token==='string';}
export async function verifiedPanelBinding(client){
 const s=await panelSession(client);if(!s)return null;try{const u=await client.auth.getUser(s.token),m=await client.auth.mfa.getAuthenticatorAssuranceLevel(s.token);if(u?.error||m?.error||u?.data?.user?.id!==s.id||!['aal1','aal2'].includes(m?.data?.currentLevel)||(m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2'))return null;return await samePanelBinding(client,s)?s:null;}catch{return null;}
}
function allowedRpc(name,b,a){
 if(!b||!UUID.test(b.id||''))return false;
 if(name==='ravdic_wallet_snapshot_v1')return exact(a,['p_expected','p_currency'])&&a.p_expected===b.id&&CUR.test(a.p_currency||'');
 if(name==='ravdic_wallet_history_v1')return exact(a,['p_expected','p_currency','p_kind','p_limit','p_before_time','p_before_id'])&&a.p_expected===b.id&&CUR.test(a.p_currency||'')&&['ledger','payments'].includes(a.p_kind)&&Number.isInteger(a.p_limit)&&a.p_limit>=1&&a.p_limit<=50&&(a.p_before_time===null&&a.p_before_id===null||typeof a.p_before_time==='string'&&TIME.test(a.p_before_time)&&UUID.test(a.p_before_id||''));
 if(name==='ravdic_my_sessions')return exact(a,[]);
 if(name==='ai_mobile_chat_cloud_list_v1')return exact(a,['p_expected_user','p_after'])&&a.p_expected_user===b.id&&(a.p_after===null||typeof a.p_after==='string'&&RID.test(a.p_after));
 if(name==='ai_mobile_workspace_read_v1')return exact(a,['p_expected_user','p_kind'])&&a.p_expected_user===b.id&&['projects','tasks','templates'].includes(a.p_kind);
 return false;
}
const budgets={ravdic_wallet_snapshot_v1:65536,ravdic_wallet_history_v1:262144,ravdic_my_sessions:65536,ai_mobile_chat_cloud_list_v1:5500000,ai_mobile_workspace_read_v1:1100000};
const profileFields=['user_id','display_name','username','bio','language','timezone','created_at','updated_at','mobile_avatar_path'];
async function bodyJson(res,max){
 const coding=(res.headers.get('content-encoding')||'identity').trim().toLowerCase(),len=res.headers.get('content-length');
 if(!['identity','gzip','br','deflate'].includes(coding)||!res.body||!(res.headers.get('content-type')||'').toLowerCase().startsWith('application/json')||len!==null&&(!/^\d{1,10}$/.test(len)||Number(len)>max+(coding==='identity'?0:65536)))throw Error('format');
 const rd=res.body.getReader(),pieces=[];let size=0;try{for(;;){const x=await rd.read();if(x.done)break;size+=x.value.length;if(size>max){await rd.cancel();throw Error('size');}pieces.push(x.value);}}finally{rd.releaseLock();}
 if(coding==='identity'&&len!==null&&size!==Number(len))throw Error('size');const bytes=new Uint8Array(size);let offset=0;for(const p of pieces){bytes.set(p,offset);offset+=p.length;}return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));
}
export function createPanelReadTransport(client,{enabled=false,baseUrl=client?.supabaseUrl,publishableKey=client?.supabaseKey,fetcher=globalThis.fetch,timeoutMs=60000}={}){
 let base=null;try{const u=new URL(baseUrl);if(u.protocol==='https:'&&/^([a-z0-9]{1,64})[.]supabase[.]co$/.test(u.hostname)&&u.pathname==='/'&&!u.port&&!u.username&&!u.password&&!u.search&&!u.hash)base=u.origin;}catch{}
 const active=new Set();let epoch=0;function invalidate(){epoch++;for(const c of active)c.abort();active.clear();}
 async function dispatch(b,path,method,body,max){
  if(enabled!==true||!base||typeof publishableKey!=='string'||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey)||!UUID.test(b?.id||'')||typeof b.token!=='string'||!b.token)return error('not_enabled');
  const mark=epoch,ctl=new AbortController();active.add(ctl);let timer;
  try{return await Promise.race([(async()=>{
   if(!(await samePanelBinding(client,b))||ctl.signal.aborted||mark!==epoch)return error('account_changed');
   const headers={apikey:publishableKey,Authorization:'Bearer '+b.token,Accept:'application/json',...(method==='POST'?{'Content-Type':'application/json'}:{})};
   const r=await fetcher(base+path,{method,headers,...(method==='POST'?{body:JSON.stringify(body)}:{}),cache:'no-store',credentials:'omit',redirect:'error',signal:ctl.signal});
   if(r.status===401||r.status===403)return error('42501');if(!r.ok)return error('unavailable');const data=await bodyJson(r,max);
   if(ctl.signal.aborted||mark!==epoch||!(await samePanelBinding(client,b)))return error('account_changed');return {data};
  })(),new Promise(resolve=>{timer=setTimeout(()=>{ctl.abort();resolve(error('timeout'));},timeoutMs);})]);}catch{return error(mark!==epoch?'account_changed':'unavailable');}finally{clearTimeout(timer);ctl.abort();active.delete(ctl);}
 }
 return Object.freeze({
  rpc(b,name,args){if(!allowedRpc(name,b,args)||!Object.hasOwn(budgets,name))return Promise.resolve(error('invalid'));return dispatch(b,'/rest/v1/rpc/'+name,'POST',args,budgets[name]);},
  profile(b){if(!UUID.test(b?.id||''))return Promise.resolve(error('invalid'));const q=new URLSearchParams({select:profileFields.join(','),user_id:'eq.'+b.id,limit:'2'});return dispatch(b,'/rest/v1/ravdic_profiles?'+q.toString(),'GET',null,65536);},
  catalog(b){return dispatch(b,'/functions/v1/genapi','POST',{action:'catalog'},262144);},
  invalidate});
}
