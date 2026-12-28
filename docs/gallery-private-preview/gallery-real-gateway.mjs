// Actual local GoTrue, PostgREST, Storage and native gallery SQL. Only synthetic users, source PNG and credentials.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash,randomBytes,webcrypto} from 'node:crypto';
import {createGalleryHandler} from '../../supabase/functions/_shared/gallery-service.mjs';
globalThis.crypto??=webcrypto;
const AUTH='http://127.0.0.1:9999',REST='http://127.0.0.1:3000',STORAGE='http://127.0.0.1:5000',BASE='https://fixture.supabase.co';
const service=process.env.FIXTURE_STORAGE_SERVICE,publishable=process.env.FIXTURE_ANON,container=process.env.POSTGRES_CONTAINER;
assert.ok(service&&publishable&&container);
const ID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const task='1'.repeat(32),bucket='ai-studio-private-gallery';
const pass=s=>console.log('PASS: '+s);
function sql(s){return execFileSync('docker',['exec','-i',container,'psql','-X','-qAt','-U','postgres','-d','ravdic_gallery_real_fixture','-v','ON_ERROR_STOP=1'],{input:s,encoding:'utf8'}).trim();}
assert.equal(sql("select current_database()||':'||(inet_server_addr() is null)::text"),'ravdic_gallery_real_fixture:true');
async function auth(path,body,token){const r=await fetch(AUTH+path,{method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},...(body===undefined?{}:{body:JSON.stringify(body)}),redirect:'error'});const p=await r.text();return {status:r.status,data:p?JSON.parse(p):null};}
const salt=randomBytes(8).toString('hex'),password='Fixture!'+randomBytes(16).toString('hex');
const emailA='real-gallery-a-'+salt+'@example.invalid',emailB='real-gallery-b-'+salt+'@example.invalid';
const [ar,br]=await Promise.all([auth('/signup',{email:emailA,password}),auth('/signup',{email:emailB,password})]);
assert.ok([200,201].includes(ar.status)&&[200,201].includes(br.status),'local synthetic signups');
const a=ar.data,b=br.data;a.id=a.user.id;b.id=b.user.id;assert.ok(ID.test(a.id)&&ID.test(b.id)&&a.id!==b.id);
const a2=(await auth('/token?grant_type=password',{email:emailA,password})).data;
assert.ok(a2?.access_token);
const sourceA='https://api.gen-api.ru/fixture-owner-a.png',sourceB='https://api.gen-api.ru/fixture-owner-b.png';
sql("insert into public.media_generation_tasks(user_id,id,kind,model_id,mode,status,urls,reported_cost) values('"+a.id+"','"+task+"','image','recraft-v4-1','flash','success','[\""+sourceA+"\"]','1.75'),('"+b.id+"','"+task+"','image','recraft-v4-1','flash','success','[\""+sourceB+"\"]','1.75');");
const bytes=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X8XcAAAAASUVORK5CYII=','base64');
const sha=createHash('sha256').update(bytes).digest('hex');
const calls=[],sources=[];
async function transport(u,init){
 const url=new URL(u);assert.equal(url.origin,BASE);let dest;
 for(const [prefix,host] of [['/auth/v1',AUTH],['/rest/v1',REST],['/storage/v1',STORAGE]])if(url.pathname.startsWith(prefix+'/')){dest=host+url.pathname.slice(prefix.length)+url.search;break;}
 assert.ok(dest,'local route only');calls.push({path:url.pathname,method:init?.method||'GET'});const response=await fetch(dest,init);
 if(url.pathname.startsWith('/storage/v1/object/authenticated/')&&[400,404].includes(response.status)){let e={};try{e=await response.clone().json();}catch{}console.log('Synthetic Storage absence HTTP='+response.status+' code='+String(e.code??'')+' statusCode='+String(e.statusCode??'')+' error='+String(e.error??'')+' message='+String(e.message??'').slice(0,120));}return response;
}
async function source(u,init){const url=new URL(u);assert.ok([sourceA,sourceB].includes(url.href));assert.equal(init.method,'GET');const h=new Headers(init.headers);assert.equal(h.get('authorization'),null);assert.equal(h.get('apikey'),null);sources.push(url.href);return new Response(bytes,{status:200,headers:{'content-type':'image/png','content-length':String(bytes.length)}});}
const handler=createGalleryHandler({enabled:true,baseUrl:BASE,publishableKey:publishable,serviceRoleKey:service,fetcher:transport,sourceFetch:source});
const readOnlyHandler=createGalleryHandler({enabled:true,readOnly:true,baseUrl:BASE,publishableKey:publishable,serviceRoleKey:service,fetcher:transport,sourceFetch:source});
function invoke(user,body,route=handler){return route(new Request(BASE+'/functions/v1/ai-studio-gallery-preview',{method:'POST',headers:{authorization:'Bearer '+user.access_token,'content-type':'application/json'},body:JSON.stringify(body)}));}
function direct(tok,path,method='GET',body){return fetch(STORAGE+path,{method,headers:{...(tok?{Authorization:'Bearer '+tok}:{}),...(body?{'content-type':'application/json'}:{})},...(body?{body:JSON.stringify(body)}:{})});}
const list={action:'list',limit:1,cursor:null},materialize={action:'materialize',taskId:task,index:0},read={action:'read',taskId:task,index:0};
let r=await invoke(a,list);assert.equal(r.status,403);assert.equal(sources.length,0);pass('real authenticated user denied while server flag disabled');
sql("update ravdic_media_gallery_private.control set mode='pilot' where singleton;insert into ravdic_media_gallery_private.pilot_accounts values('"+a.id+"');");
r=await invoke(b,materialize);assert.equal(r.status,403);assert.equal(sources.length,0);pass('nonpilot cannot access source or private object');
r=await invoke(a,list,readOnlyHandler);assert.equal(r.status,200);assert.equal((await r.json()).rows.length,0);
r=await invoke(b,list,readOnlyHandler);assert.equal(r.status,403);
for(const body of [materialize,{action:'remove',taskId:task,index:0,confirmed:true}]){r=await invoke(a,body,readOnlyHandler);assert.equal(r.status,403);assert.deepEqual(await r.json(),{state:'read_only'});}
assert.equal(sources.length,0);assert.equal(sql('select count(*) from ravdic_media_gallery_private.assets'),'0');pass('actual owner-only read-only pilot lists empty and refuses both mutations without creating assets');
r=await invoke(a,materialize);assert.equal(r.status,200,'real materialization HTTP '+r.status);assert.equal((await r.json()).state,'ready');assert.deepEqual(sources,[sourceA]);pass('real local native claim and actual private upload verified by bytes');
const keyA=a.id+'/'+task+'/0/'+sha+'.png',keyB=b.id+'/'+task+'/0/'+sha+'.png';
r=await invoke(a,list);assert.equal(r.status,200);let page=await r.json();assert.equal(page.rows.length,1);assert.equal(page.rows[0].userChargeMinor,null);assert.equal(page.next,null);assert.ok(!JSON.stringify(page).includes('https://')&&!JSON.stringify(page).includes('objectKey'));pass('real own list returns bounded safe metadata without URLs');
r=await invoke(a,read);assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'private, no-store');assert.equal(createHash('sha256').update(Buffer.from(await r.arrayBuffer())).digest('hex'),sha);pass('actual mediated Storage bytes match source digest');
for(const t of [a.access_token,b.access_token])assert.ok(!(await direct(t,'/object/authenticated/'+bucket+'/'+keyA)).ok,'direct authenticated storage denied');
assert.ok(!(await direct(null,'/object/public/'+bucket+'/'+keyA)).ok,'direct public storage denied');pass('real direct owner, foreign and public access denied');
sql("insert into ravdic_media_gallery_private.pilot_accounts values('"+b.id+"');");
r=await invoke(b,materialize);assert.equal(r.status,200);assert.equal((await r.json()).state,'ready');assert.deepEqual(sources,[sourceA,sourceB]);r=await invoke(b,read);assert.equal(r.status,200);assert.equal(createHash('sha256').update(Buffer.from(await r.arrayBuffer())).digest('hex'),sha);assert.equal(sql("select count(*) from ravdic_media_gallery_private.assets where state='ready'"),'2');pass('same task ID remains separately bound for two real accounts');
r=await invoke(a,{action:'read',taskId:task,index:0,owner:b.id});assert.equal(r.status,400);pass('caller cannot choose foreign owner');
const logout=await auth('/logout?scope=others',undefined,a.access_token);assert.ok([200,204].includes(logout.status));r=await invoke(a2,read);assert.ok([401,403].includes(r.status),'revoked session must be denied');r=await invoke(a,read);assert.equal(r.status,200);r=await invoke(b,read);assert.equal(r.status,200);pass('genuine other-session revocation stops stale reads without affecting current or other user');
r=await invoke(a,{action:'remove',taskId:task,index:0,confirmed:false});assert.equal(r.status,400);assert.ok((await direct(service,'/object/authenticated/'+bucket+'/'+keyA)).ok);pass('unconfirmed delete leaves actual object intact');
r=await invoke(a,{action:'remove',taskId:task,index:0,confirmed:true});const result=await r.json();
assert.equal(r.status,200,'real delete response HTTP '+r.status+' state='+result.state);assert.equal(result.state,'deleted');
assert.ok(!(await direct(service,'/object/authenticated/'+bucket+'/'+keyA)).ok);assert.ok((await direct(service,'/object/authenticated/'+bucket+'/'+keyB)).ok);
assert.equal(sql("select state from ravdic_media_gallery_private.assets where user_id='"+a.id+"' and task_id='"+task+"'"),'deleted');pass('actual source owner object deleted and confirmed absence, other owner preserved');
r=await invoke(a,materialize);assert.equal(r.status,200);assert.equal((await r.json()).state,'not_claimed');assert.equal(sources.length,2);pass('deleted item cannot be reimported or regenerate');
sql("update ravdic_media_gallery_private.control set mode='disabled' where singleton;delete from ravdic_media_gallery_private.pilot_accounts;");
r=await invoke(b,read);assert.equal(r.status,403);pass('disabled gate restored denies subsequent access; fixture disposable');
