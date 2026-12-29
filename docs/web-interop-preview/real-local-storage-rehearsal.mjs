// Real local-only Supabase API rehearsal. No production URL, data, secrets, or paid provider.
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createUploadStorage} from "./shared-upload-worker.mjs";
import {createDeleteStorageTransport} from "./shared-delete-worker.mjs";
import {hydrateAttachments} from "../../supabase/functions/genapi/attachments.mjs";
const api=new URL(process.env.API_URL??""),db=new URL(process.env.DB_URL??"");
for(const u of [api,db])if(!["127.0.0.1","localhost"].includes(u.hostname))throw Error("LOCAL_FIXTURE_ONLY");
if(api.protocol!=="http:"||db.protocol!=="postgresql:"||!["55421"].includes(api.port)||!["55422"].includes(db.port))throw Error("LOCAL_FIXTURE_PORTS_ONLY");
const service=process.env.SERVICE_ROLE_KEY,anon=process.env.ANON_KEY;if(!service||!anon)throw Error("LOCAL_KEYS_REQUIRED");
const serviceHeaders={apikey:service,authorization:"Bearer "+service,"content-type":"application/json"};
const exact=(res,stage)=>{if(!res.ok)throw Error(stage+" HTTP "+res.status);};
const query=sql=>execFileSync("psql",[db.toString(),"-v","ON_ERROR_STOP=1","-At","-c",sql],{encoding:"utf8",stdio:["ignore","pipe","pipe"]}).trim();
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
async function syntheticUser(label){
 const email="fixture-"+label+"@example.test",password="Fixture-"+crypto.randomUUID();
 const created=await fetch(api.origin+"/auth/v1/admin/users",{method:"POST",headers:serviceHeaders,body:JSON.stringify({email,password,email_confirm:true})});exact(created,"create local auth");
 const user=await created.json();if(!uuid.test(user.id))throw Error("local user id");
 const login=await fetch(api.origin+"/auth/v1/token?grant_type=password",{method:"POST",headers:{apikey:anon,"content-type":"application/json"},body:JSON.stringify({email,password})});exact(login,"local sign in");
 const signed=await login.json();if(!signed.access_token||signed.user?.id!==user.id)throw Error("local session mismatch");return {id:user.id,token:signed.access_token};
}
const a=await syntheticUser("a"),b=await syntheticUser("b");
const bucket=await fetch(api.origin+"/storage/v1/bucket",{method:"POST",headers:serviceHeaders,body:JSON.stringify({id:"chat-attachments",name:"chat-attachments",public:false})});exact(bucket,"local private bucket");
assert.equal(query("SELECT versioning_status FROM storage.buckets WHERE id='chat-attachments'"),"DISABLED");
query(`CREATE SCHEMA fixture_route_private;
CREATE TABLE fixture_route_private.pilot(user_id uuid PRIMARY KEY);
INSERT INTO fixture_route_private.pilot VALUES('${a.id}');
CREATE FUNCTION fixture_route_private.allowed(p_bucket text,p_name text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT p_bucket<>'chat-attachments' OR split_part(p_name,'/',2)<>'chat' OR NOT EXISTS(SELECT 1 FROM fixture_route_private.pilot WHERE user_id::text=split_part(p_name,'/',1))
$f$;
REVOKE ALL ON SCHEMA fixture_route_private FROM PUBLIC;
REVOKE ALL ON FUNCTION fixture_route_private.allowed(text,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA fixture_route_private TO authenticated;
GRANT EXECUTE ON FUNCTION fixture_route_private.allowed(text,text) TO authenticated;
CREATE POLICY fixture_storage_owner ON storage.objects FOR ALL TO authenticated USING(bucket_id='chat-attachments' AND split_part(name,'/',1)=auth.uid()::text) WITH CHECK(bucket_id='chat-attachments' AND split_part(name,'/',1)=auth.uid()::text);
CREATE POLICY fixture_storage_seal_insert ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK(fixture_route_private.allowed(bucket_id,name));
CREATE POLICY fixture_storage_seal_update ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated USING(fixture_route_private.allowed(bucket_id,name)) WITH CHECK(fixture_route_private.allowed(bucket_id,name));
CREATE POLICY fixture_storage_seal_delete ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated USING(fixture_route_private.allowed(bucket_id,name));`);
const path=(owner)=>owner+"/chat/"+crypto.randomUUID()+"/"+crypto.randomUUID()+".txt";
const pathA=path(a.id),pathB=path(b.id),raw=new TextEncoder().encode("synthetic original fixture");
const localFetch=(url,options)=>{const u=new URL(url);if(u.origin!=="https://fixture.invalid")throw Error("LOCAL_REWRITE_ONLY");return fetch(api.origin+u.pathname+u.search,options);};
const uploads=createUploadStorage({supabaseUrl:"https://fixture.invalid",serviceKey:service,fetcher:localFetch}),removal=createDeleteStorageTransport({supabaseUrl:"https://fixture.invalid",serviceKey:service,fetcher:localFetch});
assert.equal(await uploads.put(pathA,"text/plain",raw),true);assert.deepEqual(await uploads.read(pathA),raw);
assert.equal(await uploads.put(pathA,"text/plain",new TextEncoder().encode("wrong replacement")),false);assert.deepEqual(await uploads.read(pathA),raw);
const userHeaders=user=>({apikey:anon,authorization:"Bearer "+user.token});
const get=(user,p)=>fetch(api.origin+"/storage/v1/object/authenticated/chat-attachments/"+p,{headers:userHeaders(user)});
const own=await get(a,pathA);exact(own,"own read");assert.deepEqual(new Uint8Array(await own.arrayBuffer()),raw);
assert.equal((await get(b,pathA)).ok,false);
const oldUpload=await fetch(api.origin+"/storage/v1/object/chat-attachments/"+path(a.id),{method:"POST",headers:{...userHeaders(a),"content-type":"text/plain","x-upsert":"false"},body:raw});assert.equal(oldUpload.ok,false);
const bUpload=await fetch(api.origin+"/storage/v1/object/chat-attachments/"+pathB,{method:"POST",headers:{...userHeaders(b),"content-type":"text/plain","x-upsert":"false"},body:raw});exact(bUpload,"other user write");assert.deepEqual(await uploads.read(pathB),raw);
await fetch(api.origin+"/storage/v1/object/chat-attachments",{method:"DELETE",headers:{...userHeaders(a),"content-type":"application/json"},body:JSON.stringify({prefixes:[pathA]})});assert.deepEqual(await uploads.read(pathA),raw);
assert.equal(await removal.remove(pathA),true);
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments' AND name='"+pathA+"'"),"0");const absence=await removal.absence(pathA);if(absence!=="absent"){const h=await fetch(api.origin+"/storage/v1/object/chat-attachments/"+pathA,{method:"HEAD",headers:serviceHeaders});const g=await fetch(api.origin+"/storage/v1/object/authenticated/chat-attachments/"+pathA,{headers:serviceHeaders});let code={};try{const x=await g.json();code={code:x.code,error:x.error,statusCode:x.statusCode,message:typeof x.message==="string"?x.message.slice(0,120):null};}catch{}console.log("LOCAL_ABSENCE_DIAGNOSTIC",JSON.stringify({head:h.status,get:g.status,...code}));}assert.equal(absence,"absent");
assert.deepEqual(await uploads.read(pathB),raw);assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments' AND name='"+pathB+"'"),"1");
console.log("SHARED_REAL_LOCAL_STORAGE_API_PASS two local Auth accounts, exact bytes/no overwrite, own read/foreign denial, old write/delete refusal, real API absence plus DB metadata, unrelated file retained");

/* Actual deployed-identical attachment hydrator against real local Auth/PostgREST/Storage.
   Synthetic markers never appear in prompts or file metadata. */
const chatA=crypto.randomUUID(),multiA=crypto.randomUUID(),chatB=crypto.randomUUID();
query(`CREATE TABLE public.ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL);
CREATE TABLE public.multi_ai_chats(id uuid PRIMARY KEY,user_id uuid NOT NULL);
ALTER TABLE public.ai_chats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.multi_ai_chats ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.ai_chats,public.multi_ai_chats TO authenticated;
CREATE POLICY fixture_chat_owner ON public.ai_chats FOR SELECT TO authenticated USING(user_id=auth.uid());
CREATE POLICY fixture_multi_owner ON public.multi_ai_chats FOR SELECT TO authenticated USING(user_id=auth.uid());
INSERT INTO public.ai_chats VALUES('${chatA}','${a.id}'),('${chatB}','${b.id}');
INSERT INTO public.multi_ai_chats VALUES('${multiA}','${a.id}');
NOTIFY pgrst,'reload schema';`);
const endpoint=api.origin+"/rest/v1/ai_chats?id=eq."+chatA+"&select=id";
let ready=false;
for(let i=0;i<20;i++){const res=await fetch(endpoint,{headers:userHeaders(a)});if(res.ok&& (await res.json()).length===1){ready=true;break;}await new Promise(r=>setTimeout(r,500));}
assert.equal(ready,true,"PostgREST fixture schema ready");
const marker="STUDIO_BYTES_ONLY_"+crypto.randomUUID();
const docBytes=new TextEncoder().encode(marker);
const doc=(owner,kind,id,ext="txt")=>({name:"fixture."+ext,path:owner+"/"+kind+"/"+id+"/"+crypto.randomUUID()+"."+ext,mime:ext==="txt"?"text/plain":ext==="png"?"image/png":"image/gif",size:docBytes.length});
const chatDoc=doc(a.id,"chat",chatA),multiDoc=doc(a.id,"multi",multiA),foreignDoc=doc(b.id,"chat",chatB),wrongChat=doc(a.id,"chat",chatB);
for(const d of [chatDoc,multiDoc,foreignDoc,wrongChat])assert.equal(await uploads.put(d.path,d.mime,docBytes),true);
const fetches=[];let dispatches=0;
const fixtureFetch=(url,options)=>{const u=new URL(url);assert.equal(u.origin,api.origin,"no external provider or network target");fetches.push(u.pathname);return fetch(url,options);};
const prompt="Summarize the attached file.";
const material=(files)=>[{role:"user",content:prompt,attachments:files}];
const hydrate=(model,files,user=a)=>hydrateAttachments(material(files),model,{userId:user.id,supabaseUrl:api.origin,supabaseKey:anon,authorization:"Bearer "+user.token,fetcher:fixtureFetch});
const dispatch=async(model,files,user=a)=>{const messages=await hydrate(model,files,user);dispatches++;return JSON.stringify(messages);};
for(const [model,d] of [["chatgpt",chatDoc],["deepseek",chatDoc],["gemini",multiDoc]]){const out=await dispatch(model,[d]);assert.ok(out.includes(marker));assert.ok(!prompt.includes(marker));assert.ok(!JSON.stringify(d).includes(marker));}
let before=dispatches,reads=fetches.length;
await assert.rejects(dispatch("grok-4.6",[chatDoc]),/Неизвестная модель/);
assert.equal(dispatches,before);assert.equal(fetches.length,reads);
await assert.rejects(dispatch("deepseek",[foreignDoc]),/чужому файлу/);
assert.equal(dispatches,before);assert.equal(fetches.length,reads);
await assert.rejects(dispatch("deepseek",[wrongChat]),/Нет доступа/);
assert.equal(dispatches,before);
assert.equal(fetches.filter(p=>p.startsWith("/storage/")).length,3);
reads=fetches.length;assert.equal((await dispatch("deepseek",[])).includes(marker),false);assert.equal(fetches.length,reads);
const png=doc(a.id,"chat",chatA,"png"),gif=doc(a.id,"chat",chatA,"gif");
const pngBytes=new Uint8Array(Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR1sAAAAASUVORK5CYII=","base64"));
const gifBytes=new Uint8Array(Buffer.from("R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7","base64"));
for(const [d,bytes] of [[png,pngBytes],[gif,gifBytes]]){d.size=bytes.length;assert.equal(await uploads.put(d.path,d.mime,bytes),true);}
assert.ok((await dispatch("chatgpt",[png])).includes("data:image/png;base64,"));
before=dispatches;await assert.rejects(dispatch("chatgpt",[gif]),/GIF нужно преобразовать/);assert.equal(dispatches,before);
assert.equal(await removal.remove(chatDoc.path),true);assert.equal(await removal.absence(chatDoc.path),"absent");
await assert.rejects(dispatch("deepseek",[chatDoc]),/недоступно или удалено/);assert.equal(dispatches,before);
console.log("SHARED_REAL_ATTACHMENT_INGESTION_PASS actual hydrator; bytes-only marker; chat and legacy multi; exact owner; unsupported model before fetch; removed draft no fetch; PNG accepted, raw GIF refused, deleted object not dispatched");
