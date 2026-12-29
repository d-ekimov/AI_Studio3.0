import test from "node:test";
import assert from "node:assert/strict";
import {createProjectFilesHandler,validateProjectBytes} from "../supabase/functions/project-files/worker.mjs";
const owner="11111111-1111-4111-8111-111111111111",session="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81",project="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01",file="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02",operation="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03",storageId="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad04";
const key=owner+"/project/"+project+"/"+file+".txt",raw=new TextEncoder().encode("synthetic marker"),sha=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",raw)),v=>v.toString(16).padStart(2,"0")).join("");
const auth="Bearer header."+Buffer.from(JSON.stringify({sub:owner,session_id:session,aal:"aal2"})).toString("base64url")+".signature";
const unknown=()=>Response.json({code:"AccessDenied"},{status:404});
const missing=()=>Response.json({statusCode:"404",error:"not_found",message:"Object not found"},{status:400});
function fixture({wrongPath=false,lostUpload=false,downloadRevoked=false,loseDelete=false,duplicateCleanup=false,denyPresence=false}={}){
 let object=null,claimed=false,readCount=0,cleanupClaimed=duplicateCleanup,events=[];
 const b={fileId:file,claimId:operation,objectKey:wrongPath?"22222222-2222-4222-8222-222222222222/project/"+project+"/"+file+".txt":key,name:"fixture.txt",mime:"text/plain",bytes:raw.length};
 const full={...b,storageId,storageVersion:"v1",sha256:sha};
 const env=n=>({PROJECT_FILES_GATEWAY_ENABLED:"true",PROJECT_FILES_ALLOWED_ORIGINS:"https://site.invalid",SUPABASE_SERVICE_ROLE_KEY:"fixture-service"}[n]);
 const verifyUser=async()=>({user:{id:owner},authorization:auth,supabaseUrl:"https://db.invalid"});
 async function fetcher(url,opt){
  const u=new URL(url),method=opt.method||"GET";events.push([u.pathname,method]);assert.equal(opt.redirect,"error");
  assert.equal(new Headers(opt.headers).get("authorization"),"Bearer fixture-service");
  if(u.pathname.startsWith("/rest/v1/rpc/")){
   const rpc=u.pathname.split("/").pop(),args=JSON.parse(opt.body);assert.equal(args.p_owner,owner);assert.equal(args.p_session,session);
   if(rpc.endsWith("_claim_v1")&&!rpc.includes("cleanup")){assert.equal(args.p_project,project);if(claimed)return Response.json({state:"claimed"});claimed=true;return Response.json({state:"claimed",...b});}
   if(rpc.includes("observe_upload"))return Response.json({state:"observed",fileId:file,objectKey:key,storageId,storageVersion:"v1",bytes:String(raw.length),mime:"text/plain"});
   if(rpc.endsWith("_verify_v1")){assert.equal(args.p_sha256,sha);assert.equal(args.p_storage_version,"v1");return Response.json({state:"verified"});}
   if(rpc.includes("fail_claim")){assert.equal(args.p_terminal,true);return Response.json({state:"deleting"});}
   if(rpc.includes("read_binding"))return Response.json(downloadRevoked&&readCount++>0?{state:"not_found"}:{state:"active",...full});
   if(rpc.includes("cleanup_claim")){if(cleanupClaimed)return Response.json({state:"cleanup_pending"});cleanupClaimed=true;return Response.json({state:"claimed",...full});}
   if(rpc.includes("cleanup_status"))return Response.json({state:"cleanup_pending",...full,objectPresent:!!object});
   if(rpc.includes("cleanup_finish")){assert.equal(object,null);assert.equal(args.p_api_absent,true);return Response.json({state:"deleted"});}
   throw Error(rpc);
  }
  if(method==="POST"){assert.equal(new Headers(opt.headers).get("x-upsert"),"false");object=new Uint8Array(opt.body);if(lostUpload)throw Error("lost");return Response.json({Key:"chat-attachments/"+key});}
  if(method==="DELETE"){assert.deepEqual(JSON.parse(opt.body),{prefixes:[key]});object=null;if(loseDelete)throw Error("lost");return Response.json([]);}
  if(method==="GET"){if(denyPresence)return unknown();return object?new Response(object):missing();}
  throw Error("unexpected");
 }
 const handler=createProjectFilesHandler({env,verifyUser,fetcher});
 return {events,handler,put:()=>object=raw,get:()=>object,req:(action,data=raw,origin="https://site.invalid")=>new Request("https://worker.invalid/?action="+action+"&projectId="+project+"&fileId="+file+(action==="download"?"":"&operationId="+operation),{method:action==="download"?"GET":"POST",headers:{authorization:auth,origin,"content-type":"text/plain"},...(action==="upload"?{body:data}:{})})};
}
test("create-only upload, exact private bytes verified by re-download",async()=>{const f=fixture();let res=await f.handler(f.req("upload"));assert.equal(res.status,200);assert.deepEqual(await res.json(),{state:"verified",fileId:file});assert.deepEqual(f.get(),raw);assert.equal(f.events.filter(([p,m])=>p.startsWith("/storage")&&m==="POST").length,1);});
test("wrong exact project path cannot access Storage",async()=>{const f=fixture({wrongPath:true});assert.equal((await f.handler(f.req("upload"))).status,409);assert.equal(f.events.some(([p])=>p.startsWith("/storage")),false);});
test("lost upload response does not trigger a second upload or verification",async()=>{const f=fixture({lostUpload:true});assert.equal((await f.handler(f.req("upload"))).status,409);assert.equal((await f.handler(f.req("upload"))).status,409);assert.equal(f.events.filter(([p,m])=>p.startsWith("/storage")&&m==="POST").length,1);assert.equal(f.events.some(([p])=>p.endsWith("_verify_v1")),false);});
test("unverified body never uploads and absence proof is exact",async()=>{const f=fixture();let bad=raw.slice();bad[0]=0;assert.equal((await f.handler(f.req("upload",bad))).status,400);assert.equal(f.events.some(([p,m])=>p.startsWith("/storage")&&m==="POST"),false);assert.equal(f.events.some(([p])=>p.includes("fail_claim")),true);const denied=fixture({denyPresence:true});assert.equal((await denied.handler(denied.req("upload",bad))).status,400);assert.equal(denied.events.some(([p])=>p.includes("fail_claim")),false);});
test("download validates SHA and binding after fetch, no public cache or inline preview",async()=>{const f=fixture();f.put();let r=await f.handler(f.req("download"));assert.equal(r.status,200);assert.match(r.headers.get("cache-control"),/no-store/);assert.match(r.headers.get("content-disposition"),/attachment/);assert.deepEqual(new Uint8Array(await r.arrayBuffer()),raw);const x=fixture({downloadRevoked:true});x.put();r=await x.handler(x.req("download"));assert.equal(r.status,404);assert.equal((await r.json()).state,"not_found");});
test("single Storage delete, explicit absence then cleanup receipt, lost response recovered",async()=>{const f=fixture({loseDelete:true});f.put();const r=await f.handler(f.req("cleanup"));assert.equal(r.status,200);assert.equal((await r.json()).state,"deleted");assert.equal(f.events.filter(([p,m])=>p.startsWith("/storage")&&m==="DELETE").length,1);});
test("duplicate cleanup never resends delete, permission errors do not prove absence",async()=>{const f=fixture({duplicateCleanup:true});f.put();let r=await f.handler(f.req("cleanup"));assert.equal(r.status,409);assert.equal(f.events.some(([p,m])=>m==="DELETE"),false);const x=fixture({denyPresence:true});x.put();r=await x.handler(x.req("cleanup"));assert.equal(r.status,409);assert.equal(x.events.some(([p])=>p.includes("cleanup_finish")),false);});
test("origin and route validation",async()=>{const f=fixture();assert.equal((await f.handler(f.req("upload",raw,"https://wrong.invalid"))).status,403);assert.equal(f.events.length,0);});
test("image format structure, not merely file name or header",async()=>{const png=Uint8Array.from(Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9d8AAAAASUVORK5CYII=","base64"));const b={name:"1.png",mime:"image/png",bytes:png.length};assert.match(await validateProjectBytes(b,"png",png),/^[0-9a-f]{64}$/);await assert.rejects(()=>validateProjectBytes({...b,bytes:24},"png",png.slice(0,24)));});
