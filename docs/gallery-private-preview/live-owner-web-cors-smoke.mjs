import assert from 'node:assert/strict';
const url='https://zzjfceazpjpavnyyigek.supabase.co/functions/v1/ai-studio-gallery-preview';
const origin='https://d-ekimov.github.io',bad='https://outside.invalid';
const key='sb_publishable_uZhcc1D66aEzG5xqoe1jcg_Ts7NZI3V';
async function options(o){return fetch(url,{method:'OPTIONS',redirect:'error',headers:{origin:o,'access-control-request-method':'POST','access-control-request-headers':'authorization, apikey, content-type, cache-control',apikey:key},signal:AbortSignal.timeout(12000)});}
async function unauthorized(o){return fetch(url,{method:'POST',redirect:'error',headers:{origin:o,apikey:key,'content-type':'application/json'},body:JSON.stringify({action:'list',limit:1,cursor:null}),signal:AbortSignal.timeout(12000)});}
const a=await options(origin),f=await options(bad),x=await unauthorized(origin),y=await unauthorized(bad);
console.log(JSON.stringify({good:a.status,goodOrigin:a.headers.get('access-control-allow-origin'),goodExpose:a.headers.get('access-control-expose-headers'),foreign:f.status,foreignOrigin:f.headers.get('access-control-allow-origin'),anonymous:x.status,foreignAnonymous:y.status}));
assert.ok([200,204].includes(a.status));assert.equal(a.headers.get('access-control-allow-origin'),origin);assert.match(a.headers.get('access-control-expose-headers')||'',/content-encoding/i);assert.equal(f.status,403);assert.equal(f.headers.get('access-control-allow-origin'),null);assert.ok([401,403].includes(x.status));assert.ok([401,403].includes(y.status));console.log('OWNER_WEB_LIVE_ANONYMOUS_CORS_PASS');
