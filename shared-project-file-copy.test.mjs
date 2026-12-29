import test from "node:test";import assert from "node:assert/strict";import {readFile} from "node:fs/promises";
import {createSharedHistoryClient} from "./shared-history-client.mjs";
const owner="11111111-1111-4111-8111-111111111111",session="11111111-1111-4111-8111-111111111112",project="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed01",file="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed02",batch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed03",item="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed04",chat="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed05",branch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed06",round="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed07",request="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed08";
const token="x."+Buffer.from(JSON.stringify({sub:owner,session_id:session,role:"authenticated"})).toString("base64url")+".x";
const desc={sourceId:file,name:"private.txt",mime:"text/plain",size:5,ext:"txt",sha256:"a".repeat(64)},models=["gpt-6-sol","gemini-3-7-flash"];
async function fixture({kind="chat",failCopy=false,alreadyReady=false}={}){
 let state=alreadyReady?"ready":"prepared",calls=[],n=0;const ids=[request,round,branch];
 const itemRow=()=>({item,name:desc.name,mime:desc.mime,size:desc.size,state:state==="ready"?"received":"pending"});
 const row=()=>({state,batch,revision:2,items:[itemRow()],...(kind==="multi"?{chatId:chat,branchId:branch,roundId:round,modelIds:models}:{})});
 const client=await createSharedHistoryClient({auth:{getSession:async()=>({data:{session:{user:{id:owner},access_token:token}}})},supabaseUrl:"https://fixture.supabase.co",supabaseKey:"sb_publishable_fixture"},{enabled:true,newId:()=>ids[n++],fetcher:async(url,opt)=>{
  const body=JSON.parse(opt.body);calls.push([url,body]);if(url.endsWith("copy_capability_v1"))return Response.json({version:1,ordinary:true,multi:true});if(url.endsWith("copy" )||url.endsWith("/project-file-copy")){assert.equal(body.kind,kind);assert.equal(body.confirmed,true);assert.equal(body.fileId,file);assert.ok(!("bytes" in body));if(failCopy)return Response.json({state:"conflict"},{status:409});state="ready";return Response.json({state:"received",batch,item,fileId:file});}
  if(url.endsWith("manifest_v1"))return Response.json({state:"ready",projectId:project,revision:7,files:[desc]});
  if(url.endsWith("capability_v3"))return Response.json({version:3,enabled:true});
  if(url.endsWith("for_chat_v2"))return Response.json(alreadyReady?row():{state:"not_found"});
  if(url.endsWith("upload_prepare_v2")||url.endsWith("upload_prepare_v3")){assert.deepEqual(body.p_files,[{name:desc.name,mime:desc.mime,ext:desc.ext,size:desc.size,sha256:desc.sha256}]);return Response.json(row());}
  if(url.endsWith("upload_status_v2"))return Response.json(row());
  if(url.endsWith("project_turn_prepare_v3")){assert.equal(body.p_project,project);assert.equal(body.p_batch,batch);return Response.json({state:"prepared",revision:3});}
  if(url.endsWith("/genapi"))return Response.json({state:"settled",revision:4});
  throw Error(url);
 }});
 return {client,calls};
}
test("ordinary project files use authoritative manifest, no client blobs, existing prepared turn only after server copy receipt",async()=>{const f=await fixture();const binding={id:project,revision:7};const files=await f.client.projectCopyFiles(binding,[file],"chat",true);assert.ok(!files[0].blob);const r=await f.client.sendFiles(chat,1,"chatgpt","typed",files,{project:binding,confirmed:true});assert.equal(r.state,"settled");assert.ok(f.calls.some(([url])=>url.endsWith("project_turn_prepare_v3")));assert.equal(f.calls.filter(([url])=>url.endsWith("/project-file-copy")).length,2);});
test("wrong ready-copy receipt and denied copy never dispatch provider",async()=>{for(const opts of [{failCopy:true},{alreadyReady:true,failCopy:true}]){const f=await fixture(opts),binding={id:project,revision:7};const files=await f.client.projectCopyFiles(binding,[file],"chat",true);const r=await f.client.sendFiles(chat,1,"chatgpt","typed",files,{project:binding,confirmed:true,useExisting:opts.alreadyReady===true});assert.equal(r.state,"upload_pending");assert.equal(f.calls.some(([u])=>u.endsWith("/genapi")),false);}});
test("native destination prepare and ready uses same project copy receipt, no raw file upload",async()=>{const f=await fixture({kind:"multi"}),files=await f.client.projectCopyFiles({id:project,revision:7},[file],"multi",true);let r=await f.client.nativeUploadPrepare(chat,branch,round,request,files,models);assert.equal(r.state,"prepared");r=await f.client.nativeUploadReady(batch,files);assert.equal(r.state,"ready");assert.ok(f.calls.some(([url])=>url.endsWith("/project-file-copy")));assert.equal(f.calls.some(([url])=>url.includes("shared-native-multi-storage")),false);});
test("actual page independently chooses project file IDs and discloses persistent chat copy",async()=>{const s=await readFile(new URL("./app.js",import.meta.url),"utf8");assert.match(s,/setupProjectFileSelectionPanel/);assert.match(s,/Копии выбранных файлов останутся в переписке/);assert.match(s,/projectCopyFiles\(project,project.fileIds,'chat',true\)/);assert.match(s,/projectCopyFiles\(project,project.fileIds,'multi',true\)/);});
