// Real disposable Auth/PostgREST/Storage. Source media is a synthetic fixed PNG; NO provider access.
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createGallerySyncHandler,sourceURL,signature} from "../../supabase/functions/ai-studio-gallery-sync/worker.mjs";
const api=new URL(process.env.API_URL??""),db=new URL(process.env.DB_URL??"");
for(const u of [api,db])if(!["127.0.0.1","localhost"].includes(u.hostname))throw Error("LOCAL_FIXTURE_ONLY");
if(api.protocol!=="http:"||db.protocol!=="postgresql:"||api.port!=="54321"||db.port!=="54322")throw Error("LOCAL_FIXTURE_PORTS_ONLY");
const service=process.env.SERVICE_ROLE_KEY,anon=process.env.ANON_KEY;
assert.ok(service&&anon,"local fixture keys required");
const query=sql=>execFileSync("psql",[db.toString(),"-v","ON_ERROR_STOP=1","-At","-c",sql],{encoding:"utf8",stdio:["ignore","pipe","pipe"]}).trim();
const headers=(token=anon,key=anon)=>({apikey:key,authorization:"Bearer "+token,"content-type":"application/json"});
const id=()=>crypto.randomUUID(),task=()=>id().replaceAll("-",""),uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
async function login(email,password){const r=await fetch(api.origin+"/auth/v1/token?grant_type=password",{method:"POST",headers:headers(),body:JSON.stringify({email,password})});assert.equal(r.ok,true,"local sign in");const x=await r.json();const c=JSON.parse(Buffer.from(x.access_token.split(".")[1],"base64url").toString("utf8"));assert.ok(uuid.test(c.session_id));return {id:x.user.id,token:x.access_token,sid:c.session_id,aal:c.aal};}
async function account(label){const email="gallery-"+label+"@example.test",password="Fixture-"+id();const r=await fetch(api.origin+"/auth/v1/admin/users",{method:"POST",headers:headers(service,service),body:JSON.stringify({email,password,email_confirm:true})});assert.equal(r.ok,true,"local synthetic account");const first=await login(email,password),second=await login(email,password);assert.equal(first.id,second.id);assert.notEqual(first.sid,second.sid);return {first,second,email,password};}
const {first:a1,second:a2}=await account("a"),{first:b}=await account("b");
const bucket=await fetch(api.origin+"/storage/v1/bucket",{method:"POST",headers:headers(service,service),body:JSON.stringify({id:"ai-studio-private-gallery",name:"ai-studio-private-gallery",public:false,file_size_limit:48000000,allowed_mime_types:["image/png","image/jpeg","image/webp","video/mp4","audio/mpeg"]})});
assert.equal(bucket.ok,true,"local private bucket");assert.equal(query("SELECT versioning_status FROM storage.buckets WHERE id='ai-studio-private-gallery'"),"DISABLED");
async function rpcRaw(name,args,user,privileged=false){return fetch(api.origin+"/rest/v1/rpc/"+name,{method:"POST",headers:privileged?headers(service,service):headers(user?.token),body:JSON.stringify(args)});}
async function rpc(name,args,user,privileged=false){const r=await rpcRaw(name,args,user,privileged);if(!r.ok){const x=await r.json().catch(()=>({}));throw Error(name+" HTTP "+r.status+" "+(x.code??"")+" "+String(x.message??"").slice(0,200));}return r.json();}
const cap=u=>rpc("ai_gallery_sync_capability_v2",{p_expected:u.id},u);
let ready=false;for(let i=0;i<30;i++){const r=await rpcRaw("ai_gallery_sync_capability_v2",{p_expected:a1.id},a1);if(r.ok){ready=true;break;}await new Promise(r=>setTimeout(r,500));}assert.equal(ready,true);
assert.deepEqual(await cap(a1),{version:2,enabled:false,writeEnabled:false});
query("UPDATE ravdic_media_gallery_private.control SET mode='pilot',sync_read_ready=true,sync_write_ready=true");
assert.deepEqual(await cap(a2),{version:2,enabled:true,writeEnabled:true});
assert.equal((await rpc("ai_gallery_sync_capability_v2",{p_expected:a1.id},b)).enabled,false);
const t=task(),t2=task(),t3=task(),tb=task();
const synthetic="https://gen-api.storage.yandexcloud.net/synthetic/";
function add(user,t,parts){query("INSERT INTO public.media_generation_tasks(user_id,id,kind,urls) VALUES('"+user.id+"','"+t+"','image','"+JSON.stringify(parts.map(p=>synthetic+p))+"'::jsonb)");}
add(a1,t,["one","two","bad"]);add(a1,t2,["three"]);add(a1,t3,["four"]);add(b,tb,["foreign"]);
const raw=Uint8Array.from(Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a0voAAAAASUVORK5CYII=","base64"));
assert.equal(signature("image/png",raw),true);assert.equal(signature("image/png",raw.slice(0,24)),false);
for(const invalid of ["http://api.gen-api.ru/file","https://api.gen-api.ru.evil.invalid/file","https://user@api.gen-api.ru/file","https://127.0.0.1/file","https://api.gen-api.ru:444/file","https://api.gen-api.ru/file#x","https://api.gen-api.ru/"])assert.throws(()=>sourceURL(invalid));
let sourceCalls=0,uploads=0,deletes=0,loseUpload=true,loseFinish=false,loseDelete=true,wrongAbsence=false;
let pauseDelete=null,enteredDelete=null;
const fetcher=async (input,opts={})=>{
 const u=new URL(String(input));
 if(u.origin!==api.origin){
  assert.equal(u.origin,new URL(synthetic).origin,"external source fixed synthetic host");
  assert.ok(u.href.startsWith(synthetic));assert.equal(opts.redirect,"error");assert.equal(opts.credentials,"omit");assert.equal(opts.headers,undefined);sourceCalls++;
  if(u.pathname.endsWith("/bad"))return new Response("<html>wrong format</html>",{headers:{"content-type":"image/png"}});
  return new Response(raw,{headers:{"content-type":"image/png","content-length":String(raw.length)}});
 }
 const isUpload=u.pathname.startsWith("/storage/v1/object/ai-studio-private-gallery/")&&opts.method==="POST";
 if(isUpload){uploads++;assert.equal(opts.headers["x-upsert"],"false");}
 const isDelete=u.pathname==="/storage/v1/object/ai-studio-private-gallery"&&opts.method==="DELETE";
 if(isDelete){deletes++;if(pauseDelete){enteredDelete?.();await pauseDelete;}}
 const r=await fetch(input,opts);
 if(isUpload&&loseUpload){loseUpload=false;assert.equal(r.ok,true);await r.body?.cancel();throw Error("synthetic response loss after actual upload");}
 if(u.pathname.endsWith("ai_gallery_worker_finish_import_v2")&&loseFinish){loseFinish=false;assert.equal(r.ok,true);await r.body?.cancel();throw Error("synthetic response loss after actual finalize");}
 if(isDelete&&loseDelete){loseDelete=false;assert.equal(r.ok,true);await r.body?.cancel();throw Error("synthetic response loss after actual remove");}
 if(wrongAbsence&&u.pathname.startsWith("/storage/v1/object/authenticated/ai-studio-private-gallery/")&&!r.ok){await r.body?.cancel();return Response.json({message:"not found"},{status:404});}
 return r;
};
const env=n=>({GALLERY_SYNC_GATEWAY_ENABLED:"true",GALLERY_SYNC_LOCAL_FIXTURE:"true",GALLERY_SYNC_ALLOWED_ORIGINS:"https://fixture.example.test",SUPABASE_URL:api.origin,SUPABASE_ANON_KEY:anon,SUPABASE_SERVICE_ROLE_KEY:service}[n]);
const handler=createGallerySyncHandler({env,fetcher});
const req=(u,action,t,index=0,extra={})=>new Request("http://127.0.0.1/worker",{method:"POST",headers:{authorization:"Bearer "+u.token,"content-type":"application/json",origin:"https://fixture.example.test"},body:JSON.stringify({action,taskId:t,index,...(action==="remove"?{confirmed:true}:{}),...extra})});
const state=async(u,action,t,i=0,extra={})=>{const r=await handler(req(u,action,t,i,extra));const x=await r.json();assert.deepEqual(Object.keys(x),["state"]);return x.state;};
const list=(u,limit=20,cursor=null)=>rpc("ai_gallery_list_v2",{p_expected:u.id,p_limit:limit,p_before_time:cursor?.createdAt??null,p_before_task:cursor?.taskId??null,p_before_index:cursor?.index??null},u);
const eligible=(u)=>rpc("ai_gallery_eligible_v2",{p_expected:u.id,p_limit:20,p_before_time:null,p_before_task:null,p_before_index:null},u);
assert.equal((await eligible(a1)).items.length,5);assert.equal((await eligible(b)).items.length,1);
assert.equal(JSON.stringify(await eligible(a1)).includes("https://"),false);
assert.equal((await rpcRaw("ai_gallery_worker_begin_v2",{p_user:a1.id,p_session:a1.sid,p_aal:a1.aal,p_task:t,p_index:0,p_claim:id()},a1)).ok,false);
assert.equal((await rpcRaw("ai_gallery_worker_begin_v1",{p_user:a1.id,p_session:a1.sid,p_aal:a1.aal,p_task:t,p_index:0,p_claim:id()},null,true)).ok,false,"legacy gateway grants revoked in fixture");
assert.equal(await state(a1,"materialize",t,0,{sourceUrl:synthetic+"one"}),"invalid");
assert.equal(await state(b,"materialize",t,0),"denied");
assert.equal(sourceCalls,0);
const first=await Promise.all([state(a1,"materialize",t,0),state(a2,"materialize",t,0)]);
assert.equal(first.some(s=>s==="ready"||s==="identical_ready"),true);assert.equal(sourceCalls,1);assert.equal(uploads,1);
assert.equal(await state(a2,"materialize",t,0),"identical_ready");
assert.equal(sourceCalls,1);assert.equal(uploads,1);
const saved=(await list(a2)).rows[0];assert.equal(saved.taskId,t);assert.equal(saved.reportedProviderCost,null);assert.equal(saved.userChargeMinor,null);
const read=await handler(req(a2,"read",t)),readBytes=new Uint8Array(await read.arrayBuffer());
assert.equal(read.status,200);assert.deepEqual(readBytes,raw);assert.equal(read.headers.get("content-type"),"image/png");assert.ok(read.headers.get("cache-control").includes("no-store"));assert.equal(read.headers.get("x-content-type-options"),"nosniff");
assert.equal((await handler(req(b,"read",t))).status,404);
const objectKey=query("SELECT object_key FROM ravdic_media_gallery_private.assets WHERE task_id='"+t+"' AND result_index=0");
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='ai-studio-private-gallery' AND name='"+objectKey+"'"),"1");
const direct=await fetch(api.origin+"/storage/v1/object/authenticated/ai-studio-private-gallery/"+objectKey,{headers:headers(a2.token)});
assert.equal(direct.ok,false,"even owner must use verified gateway");
assert.throws(()=>query("UPDATE public.media_generation_tasks SET archived=true WHERE id='"+t+"'"));
assert.equal(await state(a2,"remove",t,0,{confirmed:false}),"invalid");assert.equal(deletes,0);
assert.equal(await state(b,"remove",t,0),"denied");
assert.equal(deletes,0);
// Delete the current page cursor on another device; the older ready row remains reachable.
loseFinish=true;assert.equal(await state(a1,"materialize",t,1),"review_required");
assert.equal(await state(a2,"materialize",t,1),"identical_ready");assert.equal(uploads,2);
assert.equal(await state(a1,"materialize",t2),"ready");
const page=await list(a1,1);assert.ok(page.next);assert.equal(page.rows.length,1);
assert.equal(await state(a2,"remove",page.next.taskId,page.next.index),"deleted");
const rest=await list(a1,1,page.next);assert.equal(rest.rows.length,1);assert.notEqual(rest.rows[0].taskId+":"+rest.rows[0].index,page.next.taskId+":"+page.next.index);
assert.equal(deletes,1);
// Unknown Storage 404 cannot authorize finalization, even after actual delete. Reconcile exact
// absence on explicit repeat, with zero second DELETE requests.
wrongAbsence=true;assert.equal(await state(a1,"remove",t,0),"cleanup_required");
assert.equal(query("SELECT state FROM ravdic_media_gallery_private.assets WHERE task_id='"+t+"' AND result_index=0"),"deleting");
wrongAbsence=false;assert.equal(await state(a2,"remove",t,0),"deleted");assert.equal(deletes,2);
assert.equal(await state(a2,"remove",t,0),"deleted");assert.equal(deletes,2);
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='ai-studio-private-gallery' AND name='"+objectKey+"'"),"0");
// Concurrent delete one-shot claim: the second session cannot send another delete.
assert.equal(await state(a1,"materialize",t3),"ready");
let release,entered;pauseDelete=new Promise(r=>release=r);const waiting=new Promise(r=>entered=r);enteredDelete=entered;
const removal=state(a1,"remove",t3);await waiting;
assert.equal(await state(a2,"remove",t3),"cleanup_required");assert.equal(deletes,3);release();pauseDelete=null;
assert.equal(await removal,"deleted");assert.equal(deletes,3);
assert.equal(await state(a1,"materialize",t,2),"review_required");assert.equal(await state(a2,"remove",t,2),"deleted");
assert.equal(await state(a2,"remove",t,1),"deleted");
query("UPDATE public.media_generation_tasks SET archived=true WHERE id='"+t+"'");
assert.equal(query("SELECT reported_cost FROM public.media_generation_tasks WHERE id='"+t+"'"),"99.99");
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='ai-studio-private-gallery'"),"0");
assert.equal((await list(a1)).rows.length,0);assert.equal((await list(b)).rows.length,0);
// Revoked real session need not wait for JWT expiry. Gate checks actual current session row.
query("DELETE FROM auth.sessions WHERE id='"+a1.sid+"'");
const revoked=await handler(req(a1,"read",t));assert.ok([401,403].includes(revoked.status));
assert.equal((await cap(a2)).enabled,true);
query("UPDATE ravdic_media_gallery_private.control SET sync_write_ready=false");
assert.equal(await state(a2,"materialize",tb),"denied");
assert.equal((await cap(a2)).writeEnabled,false);
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='ai-studio-private-gallery'"),"0");
console.log("REAL_GALLERY_SYNC_STORAGE_PASS: actual Auth, PostgREST, Storage, two sessions, foreign denial, duplicate/lost receipts, cursor tombstone, archive guard, private exact bytes and physical absence");
