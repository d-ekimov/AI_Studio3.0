// Disposable loopback-only real Supabase Auth/PostgREST/Storage. No production, billing or provider.
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createProjectFilesHandler} from "../../supabase/functions/project-files/worker.mjs";
import {createProjectFileCopyHandler} from "../../supabase/functions/project-file-copy/worker.mjs";
import {createDeleteStorageTransport,createDeleteStore,runDeleteTicket} from "./shared-delete-worker.mjs";
const api=new URL(process.env.API_URL??""),db=new URL(process.env.DB_URL??"");
for(const u of [api,db])if(!["127.0.0.1","localhost"].includes(u.hostname))throw Error("LOCAL_FIXTURE_ONLY");
if(api.protocol!=="http:"||db.protocol!=="postgresql:"||api.port!=="54321"||db.port!=="54322")throw Error("LOCAL_FIXTURE_PORTS_ONLY");
const service=process.env.SERVICE_ROLE_KEY,anon=process.env.ANON_KEY;if(!service||!anon)throw Error("LOCAL_KEYS_REQUIRED");
const query=sql=>execFileSync("psql",[db.toString(),"-v","ON_ERROR_STOP=1","-At","-c",sql],{encoding:"utf8",stdio:["ignore","pipe","pipe"]}).trim();
const id=()=>crypto.randomUUID(),uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const headers=(token=anon,key=anon)=>({apikey:key,authorization:"Bearer "+token,"content-type":"application/json"});
async function login(email,password){const r=await fetch(api.origin+"/auth/v1/token?grant_type=password",{method:"POST",headers:headers(),body:JSON.stringify({email,password})});assert.equal(r.ok,true,"local sign in");const x=await r.json();assert.ok(uuid.test(x.user.id));const claims=JSON.parse(Buffer.from(x.access_token.split(".")[1],"base64url").toString("utf8"));assert.ok(uuid.test(claims.session_id));return {id:x.user.id,token:x.access_token,sid:claims.session_id,aal:claims.aal};}
async function account(label){const email="project-files-"+label+"@example.test",password="Fixture-"+id();const r=await fetch(api.origin+"/auth/v1/admin/users",{method:"POST",headers:headers(service,service),body:JSON.stringify({email,password,email_confirm:true})});assert.equal(r.ok,true,"local synthetic account");const first=await login(email,password),second=await login(email,password);assert.equal(first.id,second.id);assert.notEqual(first.sid,second.sid);return {first,second};}
const {first:a1,second:a2}=await account("a"),{first:b}=await account("b");
const bucket=await fetch(api.origin+"/storage/v1/bucket",{method:"POST",headers:headers(service,service),body:JSON.stringify({id:"chat-attachments",name:"chat-attachments",public:false,file_size_limit:10485760,allowed_mime_types:["text/plain","image/png"]})});assert.equal(bucket.ok,true,"local private bucket");
assert.equal(query("SELECT versioning_status FROM storage.buckets WHERE id='chat-attachments'"),"DISABLED");
async function rpcRaw(name,args,user,privileged=false){return fetch(api.origin+"/rest/v1/rpc/"+name,{method:"POST",headers:privileged?headers(service,service):headers(user?.token),body:JSON.stringify(args)});}
async function rpc(name,args,user,privileged=false){const r=await rpcRaw(name,args,user,privileged);if(!r.ok){const x=await r.json().catch(()=>({}));throw Error(name+" HTTP "+r.status+" "+(x.code??"")+" "+String(x.message??"").slice(0,180));}return r.json();}
const cap=u=>rpc("ai_shared_workspace_capability_v2",{p_expected:u.id},u);
let ready=false;for(let i=0;i<30;i++){const r=await rpcRaw("ai_shared_workspace_capability_v2",{p_expected:a1.id},a1);if(r.status===403){ready=true;break;}await new Promise(r=>setTimeout(r,500));}assert.equal(ready,true);
query(`INSERT INTO ravdic_legacy_envelope_private.pilot_accounts VALUES('${a1.id}'),('${b.id}');UPDATE ravdic_legacy_envelope_private.control SET mode='pilot';
INSERT INTO ravdic_shared_route_private.pilot_accounts VALUES('${a1.id}'),('${b.id}');UPDATE ravdic_shared_route_private.control SET mode='pilot',metadata_ready=true,turn_ready=true,workspace_ready=true;`);
for(const u of [a1,b])assert.equal((await rpc("ai_shared_workspace_enroll_v2",{p_owner:u.id,p_session:u.sid,p_aal:u.aal,p_confirmed:true},null,true)).state,"enrolled");
assert.equal((await rpc("ai_shared_project_files_capability_v1",{p_expected:a1.id},a1)).enabled,false);
query("UPDATE ravdic_shared_route_private.control SET project_files_ready=true,project_file_copy_ready=true,upload_ready=true,delete_ready=true,native_multi_upload_ready=true,native_multi_attachments_ready=true,multi_bridge_ready=true");
const p=id(),f=id(),rq=id(),operation=id(),raw=new TextEncoder().encode("PROJECT_FILE_ACTUAL_BYTES_SYNTHETIC");
const apply=(u,rev,op)=>rpc("ai_shared_workspace_apply_v2",{p_expected:u.id,p_revision:rev,p_mutation:id(),p_op:op},u);
assert.equal((await apply(a1,0,{action:"project_create",id:p,patch:{name:"Project file fixture"}})).state,"saved");
const prepare={p_expected:a1.id,p_project:p,p_file:f,p_request:rq,p_revision:1,p_name:"fixture.txt",p_mime:"text/plain",p_bytes:raw.length,p_confirmed:true};
assert.equal((await rpc("ai_shared_project_file_prepare_v1",prepare,a1)).state,"prepared");
assert.equal((await rpc("ai_shared_project_file_prepare_v1",prepare,a1)).state,"prepared");
const doomed=await apply(a2,1,{action:"project_delete",id:p,confirmed:true});assert.equal(doomed.state,"project_files_pending");
const key=a1.id+"/project/"+p+"/"+f+".txt";
const direct=await fetch(api.origin+"/storage/v1/object/chat-attachments/"+key,{method:"POST",headers:{...headers(a1.token),"content-type":"text/plain","x-upsert":"false"},body:raw});assert.equal(direct.ok,false,"restricted direct upload");
const env=n=>({PROJECT_FILES_GATEWAY_ENABLED:"true",PROJECT_FILE_COPY_GATEWAY_ENABLED:"true",PROJECT_FILES_LOCAL_FIXTURE:"true",SUPABASE_URL:api.origin,SUPABASE_ANON_KEY:anon,SUPABASE_SERVICE_ROLE_KEY:service}[n]);
const handler=createProjectFilesHandler({env});
function req(u,action,{file=f,project=p,op=operation,bytes=raw}={}){return new Request("http://127.0.0.1/worker?action="+action+"&projectId="+project+"&fileId="+file+(action==="download"?"":"&operationId="+op),{method:action==="download"?"GET":"POST",headers:{authorization:"Bearer "+u.token,"content-type":"text/plain"},...(action==="upload"?{body:bytes}:{})});}
let r=await handler(req(a2,"upload"));assert.equal(r.status,409,"pending ticket session fenced");assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments'"),"0");
r=await handler(req(b,"upload"));assert.equal(r.status,409,"foreign upload denied");
r=await handler(req(a1,"upload"));const uploadResult=await r.json();assert.equal(r.status,200,JSON.stringify(uploadResult));assert.equal(uploadResult.state,"verified");
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments'"),"1");
const list=u=>rpc("ai_shared_project_files_read_v1",{p_expected:u.id,p_project:p},u);
const pending=await list(a2);assert.equal(pending.pending[0].state,"verified");assert.equal(pending.pending[0].canCommit,false);assert.equal(pending.files.length,0);
const m=id();const commit={p_expected:a1.id,p_project:p,p_file:f,p_revision:1,p_mutation:m,p_confirmed:true};
assert.equal((await apply(a2,1,{action:"project_patch",id:p,patch:{notes:"parallel edit"}})).state,"saved");
assert.equal((await rpc("ai_shared_project_file_commit_v1",commit,a1)).state,"conflict");
assert.equal((await rpc("ai_shared_project_file_commit_v1",{...commit,p_revision:2},a1)).state,"saved");
assert.equal((await list(a2)).files[0].id,f);
const manifestArgs={p_expected:a2.id,p_project:p,p_revision:3,p_ids:[f],p_confirmed:true};
const manifest=await rpc("ai_shared_project_file_manifest_v1",manifestArgs,a2);
assert.equal(manifest.state,"ready");assert.equal(manifest.files[0].sourceId,f);assert.equal(manifest.files[0].name,"fixture.txt");assert.equal(manifest.files[0].size,raw.length);assert.equal(Object.hasOwn(manifest.files[0],"objectKey"),false);
assert.equal((await rpc("ai_shared_project_file_manifest_v1",{...manifestArgs,p_confirmed:false},a2)).state,"consent_required");
assert.equal((await rpc("ai_shared_project_file_manifest_v1",{...manifestArgs,p_ids:[f,f]},a2)).state,"invalid");
assert.equal((await rpc("ai_shared_project_file_manifest_v1",{...manifestArgs,p_ids:[id()]},a2)).state,"reference_conflict");
assert.equal((await rpc("ai_shared_project_file_manifest_v1",{...manifestArgs,p_revision:2},a2)).state,"conflict");
assert.equal((await rpc("ai_shared_project_file_manifest_v1",{...manifestArgs,p_expected:b.id},b)).state,"not_found");
const sourceArgs={p_owner:a2.id,p_session:a2.sid,p_aal:a2.aal,p_project:p,p_file:f,p_revision:3};
const source=await rpc("ai_shared_project_file_copy_binding_v1",sourceArgs,null,true);
assert.equal(source.state,"active");assert.equal(source.objectKey,key);assert.equal(source.sha256,manifest.files[0].sha256);assert.equal(source.revision,3);
assert.equal((await rpcRaw("ai_shared_project_file_copy_binding_v1",{...sourceArgs,p_session:b.sid},null,true)).ok,false);
assert.equal((await rpcRaw("ai_shared_project_file_copy_binding_v1",sourceArgs,a2)).ok,false);
const chat=id();assert.equal((await rpc("ai_shared_chat_metadata_v2",{p_expected:a2.id,p_chat:chat,p_request:id(),p_revision:0,p_action:"create",p_title:"Copy conversation",p_model:"chatgpt"},a2)).state,"saved");
const {sourceId,...descriptor}=manifest.files[0];const batchRes=await rpc("ai_shared_upload_prepare_v2",{p_expected:a2.id,p_chat:chat,p_request:id(),p_revision:1,p_files:[descriptor]},a2);
assert.equal(batchRes.state,"prepared");const batch=batchRes.batch,item=batchRes.items[0].item,target=a2.id+"/chat/"+chat+"/"+item+".txt";
const copyHandler=createProjectFileCopyHandler({env});
function copyRequest(u){return new Request("http://127.0.0.1/copy",{method:"POST",headers:{authorization:"Bearer "+u.token,"content-type":"application/json"},body:JSON.stringify({kind:"chat",batchId:batch,itemId:item,projectId:p,fileId:sourceId,workspaceRevision:3,confirmed:true})});}
let copyResult=await copyHandler(copyRequest(b));assert.equal(copyResult.ok,false);
copyResult=await copyHandler(copyRequest(a2));const copied=await copyResult.json();assert.equal(copyResult.status,200,JSON.stringify(copied));assert.equal(copied.state,"received");
assert.equal((await rpc("ai_shared_upload_status_v2",{p_expected:a1.id,p_batch:batch},a1)).state,"ready");
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments'"),"2");
const copyBytes=await fetch(api.origin+"/storage/v1/object/authenticated/chat-attachments/"+target,{headers:headers(service,service)});assert.equal(copyBytes.ok,true);assert.deepEqual(new Uint8Array(await copyBytes.arrayBuffer()),raw);
assert.equal((await copyHandler(copyRequest(a2))).status,200);
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments'"),"2");
const turnRequest=id(),turnMessage=id();const preparedTurn=await rpc("ai_shared_turn_prepare_files_v2",{p_expected:a2.id,p_chat:chat,p_request:turnRequest,p_message:turnMessage,p_revision:batchRes.revision,p_model:"chatgpt",p_text:"Fixture question",p_batch:batch},a2);
assert.equal(preparedTurn.state,"prepared",JSON.stringify(preparedTurn));
const multiChat=id(),multiBranch=id(),multiRound=id(),nativeModels=["gpt-6-sol","gemini-3-7-flash"];
const nativeBatch=await rpc("multi_041_upload_prepare_v3",{p_expected:a1.id,p_chat:multiChat,p_branch:multiBranch,p_round:multiRound,p_request:id(),p_files:[descriptor],p_models:nativeModels},a1);
assert.equal(nativeBatch.state,"prepared",JSON.stringify(nativeBatch));const nativeItem=nativeBatch.items[0].item,nativePath=a1.id+"/multi/"+multiChat+"/"+nativeItem+".txt";
let loseAck=true,copyCalls=0;
const nativeHandler=createProjectFileCopyHandler({env,fetcher:async(url,opt)=>{
 const response=await fetch(url,opt);
 if(url.includes("/storage/v1/object/")&&opt?.method==="POST")copyCalls++;
 if(url.endsWith("ai_shared_project_file_copy_ack_v1")&&loseAck&&response.ok){loseAck=false;await response.body?.cancel();throw Error("synthetic lost receipt after actual commit");}
 return response;
}});
function nativeCopyRequest(u){return new Request("http://127.0.0.1/copy",{method:"POST",headers:{authorization:"Bearer "+u.token,"content-type":"application/json"},body:JSON.stringify({kind:"multi",batchId:nativeBatch.batch,itemId:nativeItem,projectId:p,fileId:sourceId,workspaceRevision:3,confirmed:true})});}
let nr=await nativeHandler(nativeCopyRequest(a1));await nr.body?.cancel();nr=await nativeHandler(nativeCopyRequest(a1));const nativeCopied=await nr.json();assert.equal(nr.status,200,JSON.stringify(nativeCopied));assert.equal(nativeCopied.state,"received");assert.equal(copyCalls,1);
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments'"),"3");
const nativePlan={historyMode:"standard",participants:[{modelId:nativeModels[0],name:"GPT"},{modelId:nativeModels[1],name:"Gemini"}],prompt:"Fixture native question",sharePreviousRounds:true,discussionMode:"independent"};
const made=await rpc("multi_041_create_with_attachments_v2",{p_owner:a1.id,p_session:a1.sid,p_aal:a1.aal,p_chat:multiChat,p_branch:multiBranch,p_round:multiRound,p_batch:nativeBatch.batch,p_plan:nativePlan},null,true);
assert.equal(made,multiRound);
const stopped=await rpc("multi_041_step",{p_round:multiRound,p_user:a1.id,p_action:"stop",p_attempt:null,p_result:{}},null,true);
assert.equal(stopped[0].status,"stopped");
const frozenNative=await rpc("multi_041_restore_rich_v2",{p_user:a1.id,p_chat:multiChat,p_branch:multiBranch,p_before:null,p_limit:20},null,true);
assert.equal(frozenNative.find(m=>m.role==="user").attachments[0].path,nativePath);
const nativeBytes=await fetch(api.origin+"/storage/v1/object/authenticated/chat-attachments/"+nativePath,{headers:headers(service,service)});assert.equal(nativeBytes.ok,true);assert.deepEqual(new Uint8Array(await nativeBytes.arrayBuffer()),raw);
const turn=await rpc("ai_shared_turn_claim_v2",{p_owner:a2.id,p_session:a2.sid,p_aal:a2.aal,p_chat:chat,p_request:turnRequest},null,true);
assert.equal(turn.state,"admitted",JSON.stringify(turn));assert.equal(turn.messages.flatMap(m=>m.attachments||[]).some(a=>a.path===target),true);
const settled=await rpc("ai_shared_turn_settle_v2",{p_owner:a2.id,p_chat:chat,p_request:turnRequest,p_claim:turn.claim,p_outcome:"not_dispatched"},null,true);
assert.equal(settled.state,"cancelled",JSON.stringify(settled));
const del=await rpc("ai_shared_delete_prepare_v2",{p_expected:a2.id,p_chat:chat,p_request:id(),p_revision:settled.revision,p_confirmed:true},a2);
assert.equal(del.state,"deleting",JSON.stringify(del));
const loopFetch=(url,opt)=>{const u=new URL(url);assert.equal(u.origin,"https://fixture.invalid");return fetch(api.origin+u.pathname+u.search,opt);};
const store=createDeleteStore({supabaseUrl:"https://fixture.invalid",serviceKey:service,fetcher:loopFetch});
const storage=createDeleteStorageTransport({supabaseUrl:"https://fixture.invalid",serviceKey:service,fetcher:loopFetch});
const deleted=await runDeleteTicket({owner:a2.id,ticket:del.ticket,store,storage});assert.equal(deleted.state,"deleted",JSON.stringify(deleted));assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments'"),"2");
r=await handler(req(a2,"download"));assert.equal(r.status,200);assert.deepEqual(new Uint8Array(await r.arrayBuffer()),raw);
const remaining=await fetch(api.origin+"/storage/v1/object/authenticated/chat-attachments/"+nativePath,{headers:headers(service,service)});assert.equal(remaining.ok,true);assert.deepEqual(new Uint8Array(await remaining.arrayBuffer()),raw);




assert.equal((await list(b)).state,"not_found");
r=await handler(req(a2,"download"));assert.equal(r.status,200);assert.deepEqual(new Uint8Array(await r.arrayBuffer()),raw);
r=await handler(req(b,"download"));assert.equal(r.status,404);
const directRead=await fetch(api.origin+"/storage/v1/object/authenticated/chat-attachments/"+key,{headers:headers(a1.token)});assert.equal(directRead.ok,false,"restricted direct download");
assert.equal((await rpc("ai_shared_project_file_delete_prepare_v1",{p_expected:a2.id,p_project:p,p_file:f,p_revision:3,p_mutation:id(),p_confirmed:true},a2)).state,"deleting");
r=await handler(req(a1,"download"));assert.equal(r.status,404);
assert.equal((await rpc("ai_shared_project_file_copy_binding_v1",sourceArgs,null,true)).state,"conflict");
assert.equal((await rpc("ai_shared_project_file_manifest_v1",{...manifestArgs,p_revision:4},a2)).state,"reference_conflict");
assert.equal((await apply(a1,4,{action:"project_delete",id:p,confirmed:true})).state,"project_files_pending");
r=await handler(req(a2,"cleanup",{op:id()}));const cleaned=await r.json();assert.equal(r.status,200,JSON.stringify(cleaned));assert.equal(cleaned.state,"deleted");
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments'"),"1");
const serviceRead=await fetch(api.origin+"/storage/v1/object/authenticated/chat-attachments/"+key,{headers:headers(service,service)});assert.equal(serviceRead.ok,false);
assert.equal((await list(a1)).files.length,0);assert.equal((await list(a1)).pending.length,0);
assert.equal((await rpc("ai_shared_project_file_prepare_v1",{...prepare,p_revision:4,p_request:id()},a1)).state,"gone");
assert.equal((await apply(a2,4,{action:"project_delete",id:p,confirmed:true})).state,"saved");
const surviving=await fetch(api.origin+"/storage/v1/object/authenticated/chat-attachments/"+nativePath,{headers:headers(service,service)});assert.equal(surviving.ok,true);assert.deepEqual(new Uint8Array(await surviving.arrayBuffer()),raw);
const oldNative=await rpc("multi_041_restore_rich_v2",{p_user:a1.id,p_chat:multiChat,p_branch:multiBranch,p_before:null,p_limit:20},null,true);
assert.equal(oldNative.find(m=>m.role==="user").content,nativePlan.prompt);assert.equal(oldNative.find(m=>m.role==="user").attachments[0].path,nativePath);
const stale=await rpc("ai_shared_project_file_manifest_v1",{...manifestArgs,p_revision:5},a2);assert.equal(stale.state,"not_found");
const nativeDel=await rpc("multi_041_cleanup_prepare_v2",{p_expected:a1.id,p_chat:multiChat,p_batch:null,p_request:id(),p_kind:"chat",p_confirmed:true},a1);
assert.equal(nativeDel.state,"deleting",JSON.stringify(nativeDel));
const nativeStore=createDeleteStore({supabaseUrl:"https://fixture.invalid",serviceKey:service,fetcher:loopFetch,kind:"multi"});
const nativeDeleted=await runDeleteTicket({owner:a1.id,ticket:nativeDel.ticket,store:nativeStore,storage,kind:"multi"});assert.equal(nativeDeleted.state,"deleted",JSON.stringify(nativeDeleted));
assert.equal(query("SELECT count(*) FROM storage.objects WHERE bucket_id='chat-attachments'"),"0");
assert.equal(query("SELECT count(*) FROM ravdic_shared_route_private.project_file_copy_intents"),"0");
query(`DELETE FROM auth.sessions WHERE id='${a1.sid}'`);
const denied=await handler(req(a1,"download"));assert.ok([401,403,404].includes(denied.status));
assert.equal(query("SELECT count(*) FROM ravdic_shared_route_private.project_files"),"0");
console.log("REAL_PROJECT_FILE_PAIRED_COPY_PASS real Auth + exact ordinary/native source byte copies, lost receipt no duplicate, one chat deletion leaves other/source, source deletion leaves frozen native copy, final Multi chat physically removed, no provider");
