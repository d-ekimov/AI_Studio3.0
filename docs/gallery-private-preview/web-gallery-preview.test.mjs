import test from 'node:test';
import assert from 'node:assert/strict';
import {createWebCloudGalleryPreview} from '../../cloud-gallery-preview.mjs';
import {createGalleryHandler} from '../../supabase/functions/_shared/gallery-service.mjs';
const owner='10000000-0000-4000-8000-000000000001', other='10000000-0000-4000-8000-000000000002', task='a'.repeat(32), baseUrl='https://fixture.supabase.co', publishableKey='fixture-public-key';
const png=Uint8Array.from([137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]);
const row=(x={})=>({taskId:task,index:0,kind:'image',bytes:png.length,mime:'image/png',createdAt:'2026-12-28T10:00:00.000002+00:00',model:'fixture',mode:'flash',reportedProviderCost:null,userChargeMinor:null,...x});
const json=(x,status=200)=>new Response(JSON.stringify(x),{status,headers:{'content-type':'application/json'}});
const image=(headers={})=>new Response(png,{headers:{'content-type':'image/png','cache-control':'private, no-store','x-content-type-options':'nosniff',...headers}});
function setup(handler,opts={}){
 let id=owner, token='one', mfa='aal1', cb=null, unsubscribed=false, authCalls=0;
 const calls=[],made=[],revoked=[];
 const client={auth:{getUser:async()=>{authCalls++;return {data:{user:{id}}};},getSession:async()=>({data:{session:{user:{id},access_token:token}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1',nextLevel:mfa}})},onAuthStateChange:f=>{cb=f;return {data:{subscription:{unsubscribe:()=>{unsubscribed=true;}}}};}}};
 const api=createWebCloudGalleryPreview(client,{enabled:true,baseUrl,publishableKey,fetcher:async (url,init)=>{
  assert.equal(url,baseUrl+'/functions/v1/'+(JSON.parse(init.body).action==='media-task-list'?'genapi':'ai-studio-gallery-preview'));assert.equal(init.redirect,'error');assert.equal(init.credentials,'omit');assert.equal(init.headers.Authorization,'Bearer '+token);
  const body=JSON.parse(init.body);calls.push(body);return handler(body);
 },createUrl:b=>{made.push(b);return 'blob:fixture/'+made.length;},revokeUrl:u=>revoked.push(u),...opts});
 return {api,calls,made,revoked,authCalls:()=>authCalls,unsubscribed:()=>unsubscribed,change:(a,b,event=true)=>{id=a;token=b;if(event)cb?.();},mfa:()=>{mfa='aal2';}};
}
test('disabled and wrong origin never use network or auth; mfa blocks caller',async()=>{
 for(const opts of [{enabled:false},{baseUrl:'https://fixture.supabase.co.evil.invalid/'}]){
  const x=setup(()=>{throw Error('unexpected');},opts);await x.api.list();assert.equal(x.authCalls(),0);assert.equal(x.calls.length,0);
 }
 const x=setup(()=>{throw Error('unexpected');});x.mfa();assert.equal((await x.api.list()).state,'denied');assert.equal(x.calls.length,0);
});
test('strict page: microsecond order across same millisecond, cursor and no exposed URLs',async()=>{
 const a=row({taskId:'1'.repeat(32)}),b=row({taskId:'f'.repeat(32),createdAt:'2026-12-28T10:00:00.000001Z'}),c=row({createdAt:'2026-12-28T09:59:59.999999Z'});
 const next={taskId:b.taskId,index:b.index,createdAt:b.createdAt};
 const x=setup(body=>json(body.cursor?{state:'ok',rows:[c],next:null}:{state:'ok',rows:[a,b],next}));
 assert.equal((await x.api.list({limit:2})).state,'ok');
 assert.equal((await x.api.list({limit:2,before:next})).rows[0].createdAt,c.createdAt);
 for(const rows of [[b,a],[a,a],[{...a,url:'https://provider.invalid'}],[{...a,objectKey:'private'}],[{...a,mime:'video/mp4'}]]){
  const bad=setup(()=>json({state:'ok',rows,next:null}));assert.equal((await bad.api.list()).state,'invalid_response');
 }
});
test('raw bytes require exact media type and privacy headers; revoke and close',async()=>{
 const x=setup(()=>image());const r=await x.api.open(row());assert.equal(r.state,'ok');assert.equal(x.made[0].size,png.length);
 r.release();r.release();assert.deepEqual(x.revoked,['blob:fixture/1']);
 const good=await x.api.open(row());assert.equal(good.state,'ok');x.change(other,'two');assert.deepEqual(x.revoked,['blob:fixture/1','blob:fixture/2']);
 x.api.close();assert.equal(x.unsubscribed(),true);assert.equal((await x.api.list()).state,'denied');
 for(const headers of [{'cache-control':'public'},{'x-content-type-options':'none'},{'content-type':'text/html'}]){
  const bad=setup(()=>image(headers));assert.equal((await bad.api.open(row())).state,'invalid_response');assert.equal(bad.made.length,0);
 }
});
test('late bytes from previous account or rotated token never become object URL',async()=>{
 for(const [id,token,event] of [[other,'two',true],[owner,'rotated',false]]){
  let finish,started;const gate=new Promise(r=>{finish=r;}),begin=new Promise(r=>{started=r;});
  const x=setup(async()=>{started();await gate;return image();});
  const result=x.api.open(row());await begin;x.change(id,token,event);finish();assert.equal((await result).state,'account_changed');assert.equal(x.made.length,0);
 }
});
test('copy and delete are explicit and unknown outcomes do not retry',async()=>{
 const x=setup(()=>{throw Error('connection lost');});assert.equal((await x.api.remove(task,0,false)).state,'consent_required');assert.equal(x.calls.length,0);
 assert.equal((await x.api.remove(task,0,true)).state,'unknown');assert.equal(x.calls.length,1);assert.deepEqual(x.calls[0],{action:'remove',taskId:task,index:0,confirmed:true});
 assert.equal((await x.api.materialize(task,0)).state,'unknown');assert.equal(x.calls.length,2);
});
test('gateway preflight supports exact client headers only on configured origin',async()=>{
 const allowedOrigin='https://studio.example.invalid';
 const gateway=createGalleryHandler({enabled:false,baseUrl,publishableKey,serviceRoleKey:'fixture-service-key',allowedOrigin});
 const req=origin=>new Request(baseUrl+'/functions/v1/ai-studio-gallery-preview',{method:'OPTIONS',headers:{origin,'access-control-request-method':'POST','access-control-request-headers':'authorization,content-type,apikey,cache-control'}});
 const ok=await gateway(req(allowedOrigin));assert.equal(ok.status,204);assert.equal(ok.headers.get('access-control-allow-origin'),allowedOrigin);assert.ok(ok.headers.get('access-control-expose-headers').includes('content-encoding'));assert.ok(ok.headers.get('access-control-expose-headers').includes('x-content-type-options'));
 for(const h of ['authorization','content-type','apikey','cache-control'])assert.ok(ok.headers.get('access-control-allow-headers').split(',').map(x=>x.trim()).includes(h));
 assert.equal((await gateway(req('https://wrong.invalid'))).status,403);
});

test('existing result list projects only safe metadata without exposing provider links or prompt',async()=>{
 const j={id:task,kind:'image',modelId:'fixture',createdAt:0,status:'success',urls:['https://provider.invalid/private-token'],prompt:'private fixture',requestId:'345'};
 const x=setup(body=>json({jobs:[j],nextBefore:null}));
 const out=await x.api.existing();assert.equal(out.state,'ok');assert.deepEqual(out.items,[{taskId:task,index:0,kind:'image',model:'fixture',createdAt:0}]);assert.deepEqual(x.calls,[{action:'media-task-list'}]);assert.ok(!JSON.stringify(out).includes('private'));
 const invalid=setup(()=>json({jobs:[{...j,id:'wrong'}],nextBefore:null}));assert.equal((await invalid.api.existing()).state,'invalid_response');
});

test('encoded response uses bounded decoded body and exact MIME, identity mismatch is rejected',async()=>{
 const x=setup(()=>new Response(JSON.stringify({state:'ok',rows:[],next:null}),{headers:{'content-type':'application/json','content-encoding':'gzip','content-length':'56'}}));assert.equal((await x.api.list()).state,'ok');
 const img=setup(()=>image({'content-encoding':'gzip','content-length':'45'}));assert.equal((await img.api.open(row())).state,'ok');
 const bad=setup(()=>image({'content-length':'45'}));assert.equal((await bad.api.open(row())).state,'unknown');
 const unsupported=setup(()=>image({'content-encoding':'unknown'}));assert.equal((await unsupported.api.open(row())).state,'unknown');
 const bomb=setup(()=>new Response('x'.repeat(300000),{headers:{'content-encoding':'gzip','content-length':'31'}}));assert.equal((await bomb.api.list()).state,'unknown');
});
