import test from "node:test";import assert from "node:assert/strict";
import {createProjectFileCopyHandler} from "../supabase/functions/project-file-copy/worker.mjs";
const owner="11111111-1111-4111-8111-111111111111",session="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81",project="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed01",file="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed02",batch="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed03",item="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed04",chat="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed05",claim="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed06",storageId="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed07",revision=7;
const raw=new TextEncoder().encode("project private synthetic"),hash=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",raw)),v=>v.toString(16).padStart(2,"0")).join("");
const auth="Bearer header."+Buffer.from(JSON.stringify({sub:owner,session_id:session,aal:"aal2",role:"authenticated",exp:Date.now()/1000+3600})).toString("base64url")+".signature";
function fixture({kind="chat",sourceConflict=false,sourceHashWrong=false,sourcePathWrong=false,uploadLoss=false,ackLoss=false}={}){
 let stage="reserved",writes=0,reads=0,inspections=0,stored=null,events=[],ackLost=false;
 const source={state:"active",fileId:file,projectId:project,revision,objectKey:(sourcePathWrong?"22222222-2222-4222-8222-222222222222":owner)+"/project/"+project+"/"+file+".txt",storageId,storageVersion:"source-v1",sha256:hash,name:"fixture.txt",mime:"text/plain",bytes:raw.length};
 const path=owner+"/"+kind+"/"+chat+"/"+item+".txt";
 const destination=()=>({state:stage==="reserved"?"pending":stage==="received"?"received":"claimed",chat,path,name:"fixture.txt",mime:"text/plain",size:raw.length,sha256:hash,claim:stage==="reserved"?null:claim});
 const env=n=>({PROJECT_FILE_COPY_GATEWAY_ENABLED:"true",PROJECT_FILES_ALLOWED_ORIGINS:"https://site.invalid",SUPABASE_SERVICE_ROLE_KEY:"fixture-service"}[n]);
 const verifyUser=async()=>({user:{id:owner},authorization:auth,supabaseUrl:"https://db.invalid"});
 async function fetcher(url,opt){
  const u=new URL(url),method=opt.method||"GET";events.push([u.pathname,method]);assert.equal(opt.redirect,"error");assert.equal(new Headers(opt.headers).get("authorization"),"Bearer fixture-service");
  if(u.pathname.startsWith("/rest/v1/rpc/")){const rpc=u.pathname.split("/").pop(),args=JSON.parse(opt.body);assert.equal(args.p_owner,owner);assert.equal(args.p_session,session);assert.equal(args.p_kind,kind);assert.equal(args.p_item,item);assert.equal(args.p_batch,batch);
   if(rpc.includes("_reserve_")){assert.equal(args.p_confirmed,true);assert.equal(args.p_revision,revision);return Response.json({state:stage});}
   if(rpc.includes("_inspect_")){inspections++;if(sourceConflict&&inspections>1&&stage==="reserved")return Response.json({state:"conflict"});return Response.json({state:stage,destination:destination(),...(stage==="reserved"?{source}:{})});}
   if(rpc.includes("_claim_")){assert.equal(stage,"reserved");stage="admitted";return Response.json({...destination(),state:"admitted",claim});}
   if(rpc.includes("_ack_")){assert.equal(args.p_claim,claim);if(args.p_outcome==="received"){assert.equal(args.p_sha,hash);stage="received";if(ackLoss&&!ackLost){ackLost=true;throw Error("ack lost");}return Response.json({state:"received"});}return Response.json({state:"unknown"});}
   throw Error(rpc);
  }
  if(u.pathname.endsWith(source.objectKey)){assert.equal(method,"GET");reads++;return new Response(sourceHashWrong?new Uint8Array(raw.length):raw);}
  if(u.pathname.endsWith(path)&&method==="POST"){writes++;assert.equal(new Headers(opt.headers).get("x-upsert"),"false");stored=opt.body;if(uploadLoss)throw Error("lost");return Response.json({ok:true});}
  if(u.pathname.endsWith(path)&&method==="GET")return stored?new Response(stored):new Response(null,{status:404});
  throw Error("unexpected storage");
 }
 const handler=createProjectFileCopyHandler({env,verifyUser,fetcher});
 const req=(extra={})=>new Request("https://worker.invalid",{method:"POST",headers:{authorization:auth,origin:"https://site.invalid","content-type":"application/json"},body:JSON.stringify({kind,batchId:batch,itemId:item,projectId:project,fileId:file,workspaceRevision:revision,confirmed:true,...extra})});
 return {handler,req,events,writes:()=>writes,reads:()=>reads};
}
for(const kind of ["chat","multi"])test(kind+" copies private source bytes exactly once and only returns receipt",async()=>{const f=fixture({kind});let r=await f.handler(f.req());assert.equal(r.status,200);assert.deepEqual(await r.json(),{state:"received",batch,item,fileId:file});assert.equal(f.writes(),1);assert.equal(f.reads(),1);r=await f.handler(f.req());assert.equal(r.status,200);assert.equal(f.writes(),1);assert.equal(f.reads(),1);});
test("source deletion/revision conflict or bad hash/path blocks destination claim",async()=>{for(const opts of [{sourceConflict:true},{sourceHashWrong:true},{sourcePathWrong:true}]){const f=fixture(opts);assert.equal((await f.handler(f.req())).status,409);assert.equal(f.writes(),0);assert.equal(f.events.some(([p])=>p.includes("_claim_")),false);}});
test("lost upload or ack response never reuploads; receipt reconciles",async()=>{for(const opts of [{uploadLoss:true},{ackLoss:true}]){const f=fixture(opts);await f.handler(f.req());let r=await f.handler(f.req());assert.equal(r.status,200);assert.equal((await r.json()).state,"received");assert.equal(f.writes(),1);}});
test("consent and raw client content refused",async()=>{const f=fixture();assert.equal((await f.handler(f.req({confirmed:false}))).status,400);assert.equal((await f.handler(f.req({bytes:"untrusted"}))).status,400);assert.equal(f.events.length,0);});
