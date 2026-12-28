import {verifiedPanelBinding,samePanelBinding} from './owner-panel-read-transport.mjs';
// Disabled web catalog candidate. Reads only the existing central catalog action, never a generation.
const expected={
 'gpt-6-sol':'openai','gpt-5-6-sol':'openai','gpt-5-6-luna':'openai','gpt-5-6-terra':'openai','gpt-4-1-mini':'openai',
 'deepseek-v4-1-flash':'deepseek','deepseek-v3-2':'deepseek','deepseek-v3':'deepseek',
 'gemini-3-7-flash':'gemini','gemini-3-8-flash':'gemini','gemini-2-5-flash-lite':'gemini',
 'grok-4-7':'grok','grok-4-6':'grok','grok-4':'grok','grok-4-3':'grok'
};
export const webCatalogFamilies=Object.freeze(['openai','deepseek','gemini','grok']);
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const exact=(x,keys)=>x!==null&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
const positive=x=>Number.isSafeInteger(x)&&x>0&&x<=10000000;
const fail=state=>({state});
function validate(data){
 if(!exact(data,['catalogVersion','chatLengthLimits','models'])||data.catalogVersion!==1||!exact(data.chatLengthLimits,['short','medium','long'])||data.chatLengthLimits.short!==512||data.chatLengthLimits.medium!==1024||data.chatLengthLimits.long!==2048||!Array.isArray(data.models)||data.models.length!==Object.keys(expected).length)return null;
 const ids=new Set();const out=[];
 for(const m of data.models){
  if(!exact(m,['id','family','name','contextTokens','maxOutputTokens','available','reason','pricing'])||!Object.hasOwn(expected,m.id)||expected[m.id]!==m.family||ids.has(m.id)||typeof m.name!=='string'||!m.name.trim()||m.name.length>100||!positive(m.contextTokens)||(m.maxOutputTokens!==null&&!positive(m.maxOutputTokens))||typeof m.available!=='boolean'||(m.available?m.reason!==null:!['pilot_disabled','unverified_route'].includes(m.reason))||m.pricing!==null)return null;
  ids.add(m.id);out.push(Object.freeze({...m}));
 }
 return Object.freeze(out);
}
export function createWebTextCatalogPreview(client,{enabled=false,readTransport}={}){
 let epoch=0,loaded=null;
 function invalidate(){epoch++;loaded=null;readTransport?.invalidate();}
 async function bind(){
  if(readTransport){const s=await verifiedPanelBinding(client);return s?{id:s.id,t:s.token,epoch}:null;}
  try{const u=await client.auth.getUser(),s=await client.auth.getSession(),m=await client.auth.mfa.getAuthenticatorAssuranceLevel(),id=u?.data?.user?.id,t=s?.data?.session?.access_token;
   if(u?.error||s?.error||m?.error||!UUID.test(id||'')||s?.data?.session?.user?.id!==id||typeof t!=='string'||!t||!['aal1','aal2'].includes(m?.data?.currentLevel)||(m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2'))return null;
   return {id,t,epoch};
  }catch{return null;}
 }
 async function current(a){if(a.epoch!==epoch)return false;if(readTransport)return await samePanelBinding(client,{id:a.id,token:a.t})&&a.epoch===epoch;const n=await bind();return a.epoch===epoch&&n?.id===a.id&&n?.t===a.t;}
 async function load(){if(enabled!==true)return fail('not_enabled');loaded=null;const mark=epoch,a=await bind();if(!a||mark!==epoch)return fail('denied');
  try{
   if(!(await current(a)))return fail('account_changed');
   const r=await (readTransport?readTransport.catalog({id:a.id,token:a.t}):client.functions.invoke('genapi',{body:{action:'catalog'},headers:{Authorization:'Bearer '+a.t}}));
   if(!(await current(a)))return fail('account_changed');if(r.error)return fail('unavailable');
   const models=validate(r.data);if(!models)return fail('invalid_response');loaded={a,models};return {state:'ok',models,chatLengthLimits:Object.freeze({short:512,medium:1024,long:2048})};
  }catch{return fail('unavailable');}
 }
 async function select(ids){
  if(enabled!==true)return fail('not_enabled');
  if(!Array.isArray(ids)||ids.length<1||ids.length>15||new Set(ids).size!==ids.length||ids.some(id=>typeof id!=='string'||!Object.hasOwn(expected,id)))return fail('invalid');
  const l=loaded;if(!l||!(await current(l.a))||loaded!==l){invalidate();return fail('refresh_required');}
  if(ids.some(id=>!l.models.some(m=>m.id===id&&m.available)))return fail('unavailable_model');
  // Returns stable product IDs only. Caller still needs its own authorization/billing path.
  return {state:'ok',ids:Object.freeze([...ids])};
 }
 return Object.freeze({load,select,invalidate});
}
