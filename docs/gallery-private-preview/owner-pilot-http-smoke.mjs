// A one-shot owner-approved, read-only public-boundary smoke; never signs in or calls a generation route.
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
if(process.argv[2]!=='--owner-pilot-denied-readonly')throw Error('explicit read-only smoke flag required');
const src=await readFile(new URL('../../app.js',import.meta.url),'utf8');
const base='https://zzjfceazpjpavnyyigek.supabase.co';
const configured=src.match(/const SUPABASE_URL\s*=\s*"([^"]+)"/)?.[1];
const key=src.match(/const SUPABASE_KEY\s*=\s*"(sb_publishable_[A-Za-z0-9_-]+)"/)?.[1];
assert.equal(configured,base);assert.ok(key,'existing public client key required');
const headers={apikey:key,'Content-Type':'application/json','Cache-Control':'no-store'};
async function request(label,path,method='GET',body,extra={},expected){
 const r=await fetch(base+path,{method,body:body===undefined?undefined:JSON.stringify(body),headers:{...headers,...extra},redirect:'error',signal:AbortSignal.timeout(15000),cache:'no-store'});
 console.log(label+': HTTP '+r.status);assert.ok(expected.includes(r.status),label+' unexpected HTTP '+r.status);
 if(label==='Edge anonymous gate'&&r.status===503){
  assert.ok(r.headers.get('cache-control')?.includes('no-store'));assert.equal(r.headers.get('x-content-type-options'),'nosniff');
  const reader=r.body.getReader();let size=0,parts=[];
  try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>256)throw Error('unexpected closed response size');parts.push(value);}}finally{await reader.cancel().catch(()=>{});reader.releaseLock();}
  const parsed=JSON.parse(Buffer.concat(parts.map(x=>Buffer.from(x))).toString('utf8'));assert.deepEqual(parsed,{state:'not_enabled'});console.log('Edge confirms exact not_enabled response');
 }else await r.body?.cancel();
}
await request('Edge anonymous gate','/functions/v1/ai-studio-gallery-preview','POST',{action:'list',limit:1,cursor:null},{},[401]);
await request('Wallet snapshot anonymous','/rest/v1/rpc/ravdic_wallet_snapshot_v1','POST',{p_expected:null,p_currency:'RUB'},{},[401,403]);
await request('Wallet history anonymous','/rest/v1/rpc/ravdic_wallet_history_v1','POST',{p_expected:null,p_currency:'RUB',p_kind:'ledger',p_limit:1},{},[401,403]);
await request('Wallet private schema not exposed','/rest/v1/control?select=mode&limit=0','GET',undefined,{'Accept-Profile':'ravdic_wallet_view_private'},[406]);
await request('Gallery authorization anonymous','/rest/v1/rpc/ai_gallery_authorize_v1','POST',{p_expected:null},{},[401,403]);
await request('Gallery list anonymous','/rest/v1/rpc/ai_gallery_list_v1','POST',{p_expected:null,p_limit:1},{},[401,403]);
await request('Gallery private schema not exposed','/rest/v1/assets?select=task_id&limit=0','GET',undefined,{'Accept-Profile':'ravdic_media_gallery_private'},[406]);
console.log('OWNER_PILOT_PUBLIC_DENIAL_PASS');
