import {verifiedPanelBinding,samePanelBinding} from '../../owner-panel-read-transport.mjs';
// Disabled own-profile/session preview; no public avatar publication, shared cookies,
 // password handling, account linking, logout or live client changes.
const ID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PATH=/^[0-9a-f-]{36}\/[0-9a-f]{32}\.png$/;
const exact=(x,keys)=>x!==null&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
const time=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$/.test(v)&&Number.isFinite(Date.parse(v));
const text=(v,n,min=0)=>typeof v==='string'&&[...v].length<=n&&[...v.trim()].length>=min&&!v.includes('\0');
const fields=['user_id','display_name','username','bio','language','timezone','created_at','updated_at','mobile_avatar_path'];
const error=state=>({state});
function validRow(row,owner){
 return exact(row,fields)&&row.user_id===owner&&text(row.display_name,80,1)&&(row.username===null||typeof row.username==='string'&&/^[a-z0-9_]{3,24}$/.test(row.username))&&(row.bio===null||text(row.bio,500))&&(row.language===null||text(row.language,24,1))&&(row.timezone===null||text(row.timezone,100,1))&&time(row.created_at)&&time(row.updated_at)&&(row.mobile_avatar_path===null||typeof row.mobile_avatar_path==='string'&&PATH.test(row.mobile_avatar_path)&&row.mobile_avatar_path.split('/')[0]===owner);
}
function validSessions(x){
 if(!exact(x,['total','rows'])||typeof x.total!=='string'||!/^(0|[1-9][0-9]{0,18})$/.test(x.total)||!Array.isArray(x.rows)||x.rows.length<1||x.rows.length>50||BigInt(x.total)<BigInt(x.rows.length)||x.rows.filter(r=>r?.is_current===true).length!==1||x.rows[0]?.is_current!==true)return false;
 return x.rows.every(r=>exact(r,['is_current','created_at','updated_at','not_after'])&&typeof r.is_current==='boolean'&&(r.created_at===null||time(r.created_at))&&(r.updated_at===null||time(r.updated_at))&&(r.not_after===null||time(r.not_after)));
}
const avatarLimit=2097152;
function validPng(b){
 if(!(b instanceof Uint8Array)||b.length<33||b.length>avatarLimit||![137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82].every((v,i)=>b[i]===v))return false;
 const view=new DataView(b.buffer,b.byteOffset,b.byteLength),w=view.getUint32(16),h=view.getUint32(20);
 return w>=1&&h>=1&&w<=2048&&h<=2048;
}
export function createProfileReadPreview(client,{enabled=false,readPrivateAvatar,readTransport}={}){
 let epoch=0,profile=null;
 function invalidate(){epoch++;profile=null;readTransport?.invalidate();}
 async function bind(){
  if(readTransport)return verifiedPanelBinding(client);
  try{const u=await client.auth.getUser(),s=await client.auth.getSession(),m=await client.auth.mfa.getAuthenticatorAssuranceLevel(),user=u?.data?.user,session=s?.data?.session;
   if(u?.error||s?.error||m?.error||!ID.test(user?.id||'')||session?.user?.id!==user.id||typeof session.access_token!=='string'||!session.access_token||!['aal1','aal2'].includes(m?.data?.currentLevel)||(m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2'))return null;
   return {id:user.id,token:session.access_token};
  }catch{return null;}
 }
 async function start(){const mark=epoch,b=await bind();return b&&mark===epoch?{mark,...b}:null;}
 async function current(b){if(b.mark!==epoch)return false;if(readTransport)return await samePanelBinding(client,b)&&b.mark===epoch;const now=await bind();return b.mark===epoch&&now?.id===b.id&&now?.token===b.token;}
 async function readProfile(){
  if(enabled!==true)return error('not_enabled');
  profile=null;const b=await start();if(!b)return error('denied');if(!(await current(b)))return error('account_changed');
  try{
   // Exact owner filter; never read or fetch arbitrary legacy public avatar URLs.
   const r=await (readTransport?readTransport.profile(b):client.from('ravdic_profiles').select(fields.join(',')).eq('user_id',b.id).limit(2));
   if(!(await current(b)))return error('account_changed');
   if(r?.error)return error(r.error.code==='42501'?'denied':'unavailable');
   if(!Array.isArray(r.data)||r.data.length>1)return error('invalid_response');if(r.data.length===0)return error('missing');
   const row=r.data[0];if(!validRow(row,b.id))return error('invalid_response');
   profile={b,version:row.updated_at,path:row.mobile_avatar_path};
   return {state:'ok',readOnly:true,profile:Object.freeze({owner:b.id,displayName:row.display_name,username:row.username,bio:row.bio??'',language:row.language,timezone:row.timezone,createdAt:row.created_at,updatedAt:row.updated_at,hasPrivateAvatar:row.mobile_avatar_path!==null})};
  }catch{return error('unavailable');}
 }
 async function avatar(){
  if(enabled!==true||typeof readPrivateAvatar!=='function')return error('not_enabled');
  const p=profile;if(!p)return error('profile_required');if(p.path===null)return error('missing');if(!(await current(p.b)))return error('account_changed');
  try{
   // Injected server mediator must recheck current stored auth session, current private path and
   // exact profile revision, and return authenticated bytes no-store; direct Storage/signed URL not used.
   const r=await readPrivateAvatar({expectedOwner:p.b.id,token:p.b.token,expectedProfileVersion:p.version});
   if(profile!==p||!(await current(p.b)))return error('account_changed');
   if(!exact(r,['owner','version','mime','bytes'])||r.owner!==p.b.id||r.version!==p.version||r.mime!=='image/png'||!validPng(r.bytes))return error('invalid_response');
   return {state:'ok',mime:'image/png',bytes:r.bytes.slice()};
  }catch{return error('unavailable');}
 }
 async function sessions(){
  if(enabled!==true)return error('not_enabled');const b=await start();if(!b)return error('denied');if(!(await current(b)))return error('account_changed');
  try{const r=await (readTransport?readTransport.rpc(b,'ravdic_my_sessions',{}):client.rpc('ravdic_my_sessions',{}));if(!(await current(b)))return error('account_changed');if(r?.error)return error(r.error.code==='42501'?'denied':'unavailable');if(!validSessions(r.data))return error('invalid_response');
   return {state:'ok',readOnly:true,total:r.data.total,rows:Object.freeze(r.data.rows.map(x=>Object.freeze({...x})))};
  }catch{return error('unavailable');}
 }
 return Object.freeze({readProfile,avatar,sessions,invalidate});
}
