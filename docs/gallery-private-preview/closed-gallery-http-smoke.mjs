// A one-shot owner-approved, read-only public-boundary smoke; never signs in or calls a generation route.
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
if(process.argv[2]!=='--production-denied-readonly')throw Error('explicit read-only smoke flag required');
const src=await readFile(new URL('../../app.js',import.meta.url),'utf8');
const base='https://zzjfceazpjpavnyyigek.supabase.co';
const configured=src.match(/const SUPABASE_URL\s*=\s*"([^"]+)"/)?.[1];
const key=src.match(/const SUPABASE_KEY\s*=\s*"(sb_publishable_[A-Za-z0-9_-]+)"/)?.[1];
assert.equal(configured,base);assert.ok(key,'existing public client key required');
const headers={apikey:key,'Content-Type':'application/json','Cache-Control':'no-store'};
async function request(label,path,method='GET',body,extra={},expected){
 const r=await fetch(base+path,{method,body:body===undefined?undefined:JSON.stringify(body),headers:{...headers,...extra},redirect:'error',signal:AbortSignal.timeout(15000),cache:'no-store'});
 await r.body?.cancel();console.log(label+': HTTP '+r.status);assert.ok(expected.includes(r.status),label+' unexpected HTTP '+r.status);
}
await request('Edge anonymous gate','/functions/v1/ai-studio-gallery-preview','POST',{action:'list',limit:1,cursor:null},{},[401]);
await request('Gallery authorization anonymous','/rest/v1/rpc/ai_gallery_authorize_v1','POST',{p_expected:null},{},[401,403]);
await request('Gallery list anonymous','/rest/v1/rpc/ai_gallery_list_v1','POST',{p_expected:null,p_limit:1},{},[401,403]);
await request('Gallery private schema not exposed','/rest/v1/assets?select=task_id&limit=0','GET',undefined,{'Accept-Profile':'ravdic_media_gallery_private'},[406]);
console.log('CLOSED_GALLERY_READONLY_HTTP_PASS');
