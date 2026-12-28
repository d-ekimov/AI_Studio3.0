import test from 'node:test';
import assert from 'node:assert/strict';
import {webcrypto} from 'node:crypto';
import {createGalleryHandler} from '../../supabase/functions/_shared/gallery-service.mjs';
globalThis.crypto??=webcrypto;
const owner='10000000-0000-4000-8000-000000000001',other='10000000-0000-4000-8000-000000000002',session='30000000-0000-4000-8000-000000000001',task='1'.repeat(32),base='https://fixture.supabase.co',bucket='ai-studio-private-gallery',pub='fixture-public-key',srv='fixture-service-key';
const enc=x=>Buffer.from(JSON.stringify(x)).toString('base64url');
const token=(sub=owner,extra={})=>enc({alg:'fake'})+'.'+enc({sub,role:'authenticated',session_id:session,aal:'aal1',exp:Math.floor(Date.now()/1000)+3600,...extra})+'.fake_signature_123456789';
const png=Uint8Array.from([137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]);
const digest=async b=>Buffer.from(await crypto.subtle.digest('SHA-256',b)).toString('hex');
const json=(x,status=200)=>new Response(JSON.stringify(x),{status,headers:{'content-type':'application/json'}});
const image=()=>new Response(png,{status:200,headers:{'content-type':'image/png','content-length':String(png.length)}});
const req=(body,t=token(),origin=null)=>new Request(base+'/functions/v1/ai-studio-gallery',{method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+t,...(origin?{origin}:{} )},body:JSON.stringify(body)});
const meta=(index=0)=>({taskId:task,index,kind:'image',bytes:png.length,mime:'image/png',createdAt:'2026-12-28T10:00:00Z',model:'recraft-v4-1',mode:'flash',reportedProviderCost:'1.75',userChargeMinor:null});
async function setup(options={}){
 const sha=await digest(png),key=owner+'/'+task+'/0/'+sha+'.png',source='https://api.gen-api.ru/fixture.png',sourceHash=await digest(new TextEncoder().encode(source));
 const calls=[],sources=[];let authCalls=0,keyReads=0,stored=false;
 const fetcher=async (input,init={})=>{
  const u=new URL(input),h=new Headers(init.headers);const path=u.pathname;const args=typeof init.body==='string'?JSON.parse(init.body):null;
  assert.equal(u.origin,base);calls.push({path,args,method:init.method||'GET',auth:h.get('authorization')});
  if(path==='/auth/v1/user'){assert.equal(h.get('apikey'),pub);return options.userError?json({},401):json({id:options.identity||owner,email:'synthetic@example.invalid'});}
  if(path.startsWith('/rest/v1/rpc/')){
   const name=path.split('/').at(-1);
   if(name==='ai_gallery_authorize_v1'){assert.equal(h.get('apikey'),pub);assert.equal(args.p_expected,owner);authCalls++;return json(options.denyAt!==undefined&&authCalls>=options.denyAt?false:true);}
   if(name==='ai_gallery_list_v1'){assert.equal(h.get('apikey'),pub);assert.equal(args.p_expected,owner);return json(options.page||{rows:[meta()],next:null});}
   assert.equal(h.get('apikey'),srv);assert.equal(h.get('authorization'),'Bearer '+srv);assert.equal(args.p_user,owner);
   if(name==='ai_gallery_worker_begin_v1'){assert.equal(args.p_session,session);assert.equal(args.p_aal,'aal1');return json({claimed:true,state:'fetching',kind:'image',sourceUrl:options.badSource||source,sourceHash:options.badSource?await digest(new TextEncoder().encode(options.badSource)):sourceHash,claimId:args.p_claim});}
   if(name==='ai_gallery_worker_complete_import_v1'){assert.equal(args.p_key,key);assert.equal(args.p_sha,sha);assert.equal(args.p_bytes,png.length);return json('ready');}
   if(name==='ai_gallery_worker_fail_import_v1'){return json('no_object_verified');}
   if(name==='ai_gallery_worker_read_v1'){assert.equal(args.p_session,session);keyReads++;return json({objectKey:key,sha,bytes:png.length,mime:'image/png',kind:'image'});}
   if(name==='ai_gallery_worker_remove_v1'){assert.equal(args.p_confirmed,true);return json({state:'deleting',objectKey:key,pendingImport:false});}
   if(name==='ai_gallery_worker_complete_delete_v1'){assert.equal(args.p_key,key);assert.equal(args.p_confirm_absent,true);return json(true);}
   throw Error('unexpected rpc '+name);
  }
  if(path==='/storage/v1/bucket/'+bucket){assert.equal(h.get('apikey'),srv);return json({id:bucket,public:!!options.publicBucket});}
  if(path==='/storage/v1/object/'+bucket+'/'+key){assert.equal(h.get('apikey'),srv);assert.equal(h.get('x-upsert'),'false');assert.deepEqual(init.body,png);stored=true;return json({Key:key});}
  if(path==='/storage/v1/object/'+bucket&&init.method==='DELETE'){assert.deepEqual(args,{prefixes:[key]});stored=false;return json([{}]);}
  if(path==='/storage/v1/object/authenticated/'+bucket+'/'+key){assert.equal(h.get('apikey'),srv);if(options.deleted404&&!stored)return json({code:'NoSuchKey',message:'The specified key does not exist'},404);if(options.deletedLegacy404&&!stored)return json({statusCode:'404',error:'Object not found',message:'Object not found'},400);if(options.deletedBucket404&&!stored)return json({code:'NoSuchBucket',message:'Bucket missing'},404);if(options.deleted500&&!stored)return json({},500);return image();}
  throw Error('unexpected path '+path);
 };
 const sourceFetch=async (u,init)=>{sources.push(u);assert.equal(u,source);assert.equal(init.method,'GET');const h=new Headers(init.headers);assert.equal(h.get('authorization'),null);assert.equal(h.get('apikey'),null);return image();};
 const handler=createGalleryHandler({enabled:options.enabled!==false,readOnly:options.readOnly===true,baseUrl:base,publishableKey:pub,serviceRoleKey:srv,fetcher,sourceFetch,allowedOrigin:'https://studio.example.invalid'});
 return {handler,calls,sources};
}
test('disabled gate makes no network calls; invalid origin and forged owner are rejected',async()=>{
 const off=await setup({enabled:false});assert.equal((await off.handler(req({action:'list',limit:10,cursor:null}))).status,503);assert.equal(off.calls.length,0);
 const x=await setup();assert.equal((await x.handler(req({action:'read',taskId:task,index:0},token(),'https://foreign.invalid'))).status,403);assert.equal(x.calls.length,0);
 assert.equal((await x.handler(req({action:'read',taskId:task,index:0,owner:other}))).status,400);
 assert.ok(!x.calls.some(c=>c.path.includes('worker')));
});
test('bearer is validated by Auth and mismatched claims do not reach gallery',async()=>{
 const x=await setup({identity:other});assert.equal((await x.handler(req({action:'list',limit:10,cursor:null}))).status,401);assert.equal(x.calls.length,1);
 const y=await setup({denyAt:1});assert.equal((await y.handler(req({action:'list',limit:10,cursor:null}))).status,403);assert.equal(y.calls.length,2);
});
test('bounded list is user JWT only and unsafe response rejected',async()=>{
 const x=await setup();const r=await x.handler(req({action:'list',limit:10,cursor:null}));assert.equal(r.status,200);assert.equal((await r.json()).rows.length,1);assert.ok(x.calls.every(c=>c.auth!=='Bearer '+srv));
 const y=await setup({page:{rows:[{...meta(),objectKey:'private'}],next:null}});assert.equal((await y.handler(req({action:'list',limit:10,cursor:null}))).status,503);
 const z=await setup({denyAt:2});assert.equal((await z.handler(req({action:'list',limit:10,cursor:null}))).status,403);
});
test('materialize existing output without provider credential or paid dispatch, exact private verification',async()=>{
 const x=await setup();const r=await x.handler(req({action:'materialize',taskId:task,index:0}));assert.equal(r.status,200);assert.equal((await r.json()).state,'ready');
 assert.equal(x.sources.length,1);assert.ok(x.calls.some(c=>c.path.includes('complete_import')));
 const y=await setup({badSource:'https://evil.invalid/object.png'});const bad=await y.handler(req({action:'materialize',taskId:task,index:0}));assert.equal(bad.status,503);assert.equal(y.sources.length,0);assert.ok(y.calls.some(c=>c.path.includes('fail_import')));
});
test('private byte read, revoked session and public-bucket drift fail closed',async()=>{
 const x=await setup();const r=await x.handler(req({action:'read',taskId:task,index:0}));assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'private, no-store');assert.deepEqual(new Uint8Array(await r.arrayBuffer()),png);
 const y=await setup({denyAt:3});assert.equal((await y.handler(req({action:'read',taskId:task,index:0}))).status,403);
 const z=await setup({publicBucket:true});assert.equal((await z.handler(req({action:'read',taskId:task,index:0}))).status,503);assert.ok(!z.calls.some(c=>c.path.includes('/object/authenticated/')));
});
test('deletion explicit consent, 404 absence required before native tombstone',async()=>{
 const x=await setup({deleted404:true});assert.equal((await x.handler(req({action:'remove',taskId:task,index:0,confirmed:false}))).status,400);assert.ok(!x.calls.some(c=>c.path.includes('worker')));
 const r=await x.handler(req({action:'remove',taskId:task,index:0,confirmed:true}));assert.equal(r.status,200);assert.equal((await r.json()).state,'deleted');assert.ok(x.calls.some(c=>c.path.includes('complete_delete')));
 const y=await setup({deleted500:true});assert.equal((await y.handler(req({action:'remove',taskId:task,index:0,confirmed:true}))).status,409);assert.ok(!y.calls.some(c=>c.path.includes('complete_delete')));
 const legacy=await setup({deletedLegacy404:true});assert.equal((await legacy.handler(req({action:'remove',taskId:task,index:0,confirmed:true}))).status,200);
 const wrongBucket=await setup({deletedBucket404:true});assert.equal((await wrongBucket.handler(req({action:'remove',taskId:task,index:0,confirmed:true}))).status,409);assert.ok(!wrongBucket.calls.some(c=>c.path.includes('complete_delete')));
});

test('read-only pilot denies copy and confirmed delete before worker or source calls',async()=>{
 const x=await setup({readOnly:true});
 for(const action of ['materialize','remove']){const r=await x.handler(req({action,taskId:task,index:0,...(action==='remove'?{confirmed:true}:{})}));assert.equal(r.status,403);assert.deepEqual(await r.json(),{state:'read_only'});}
 assert.equal(x.sources.length,0);assert.ok(!x.calls.some(c=>c.path.includes('worker')||c.path.includes('/storage/')));
 assert.equal((await x.handler(req({action:'list',limit:10,cursor:null}))).status,200);
 assert.equal((await x.handler(req({action:'read',taskId:task,index:0}))).status,200);
});
