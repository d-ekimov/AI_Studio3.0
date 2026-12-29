import test from "node:test";import assert from "node:assert/strict";import {readFile} from "node:fs/promises";
import {createWebCloudGalleryPreview} from "./cloud-gallery-preview.mjs";
import {createMediaTaskStore} from "./supabase/functions/genapi/media-task-runtime.mjs";
const owner="11111111-1111-4111-8111-111111111111",task="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",createdAt="2026-12-29T12:00:00Z";
const row={taskId:task,index:0,kind:"image",bytes:12,mime:"image/png",createdAt,model:"fixture",mode:"text",reportedProviderCost:null,userChargeMinor:null},eligible={taskId:task,index:1,kind:"audio",model:"fixture",mode:"text",createdAt,state:"eligible"};
function fixture({write=true,enabled=true,malformed=false}={}){
 let calls=[];const auth={getUser:async()=>({data:{user:{id:owner}}}),getSession:async()=>({data:{session:{user:{id:owner},access_token:"fixture"}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:"aal2",nextLevel:"aal2"}})}};
 const api=createWebCloudGalleryPreview({auth},{enabled:true,syncV2:true,writeEnabled:true,baseUrl:"https://fixture.supabase.co",publishableKey:"sb_publishable_fixture",fetcher:async(url,opt)=>{const body=JSON.parse(opt.body);calls.push([url,body]);assert.equal(opt.redirect,"error");
  if(url.endsWith("sync_capability_v2"))return Response.json({version:2,enabled,writeEnabled:enabled&&write});
  if(url.endsWith("list_v2"))return Response.json({state:"ok",rows:[row],next:null});
  if(url.endsWith("eligible_v2"))return Response.json({state:"ok",items:[malformed?{...eligible,sourceUrl:"https://private.invalid"}:eligible],next:null});
  if(url.endsWith("archive_status_v2"))return Response.json({state:"cleanup_required",items:[{index:0,state:"ready"}]});
  if(url.endsWith("ai-studio-gallery-sync"))return Response.json({state:"ready"});
  throw Error(url);
 }});
 return {api,calls};
}
test("v2 gallery lists and eligible results via owned private metadata, never media-task provider URL list",async()=>{const f=fixture();assert.equal((await f.api.capability()).writeEnabled,true);assert.equal((await f.api.list()).rows[0].taskId,task);assert.equal((await f.api.existing()).items[0].state,"eligible");assert.equal((await f.api.archiveStatus(task)).state,"cleanup_required");assert.equal(f.calls.some(([u])=>u.endsWith("/genapi")),false);for(const [url,body] of f.calls)assert.equal(body.p_expected,owner);assert.equal((await f.api.materialize(task,1)).state,"ready");assert.equal(f.calls.filter(([u])=>u.endsWith('ai-studio-gallery-sync')).length,1);assert.equal(f.calls.some(([u])=>u.endsWith('ai-studio-gallery-preview')),false);});
test("write disabled or unexpected source field fail closed",async()=>{const f=fixture({write:false});assert.equal((await f.api.existing()).state,"read_only");assert.equal((await f.api.materialize(task,1)).state,"read_only");assert.equal(f.calls.some(([u])=>u.endsWith("ai-studio-gallery-sync")),false);const g=fixture({malformed:true});assert.equal((await g.api.existing()).state,"invalid_response");});
test("archive safety maps exact database fence to explicit user action",async()=>{const store=createMediaTaskStore({rpc:async()=>({data:null,error:{code:"P0001",message:"gallery_cleanup_required"}})});await assert.rejects(()=>store.archive(owner,task,false),e=>e.status===409&&e.message.includes("облачные копии"));});
test("normal website gallery dedicated page, default disabled and no unsafe download URL",async()=>{const s=await readFile(new URL("./app.js",import.meta.url),"utf8"),html=await readFile(new URL("./index.html",import.meta.url),"utf8"),ui=await readFile(new URL("./cloud-gallery-preview-ui.mjs",import.meta.url),"utf8");assert.match(s,/NORMAL_GALLERY_SYNC_V2=false/);assert.match(s,/syncV2:true/);assert.match(html,/id="page-gallery"/);assert.match(ui,/save.href=r.objectUrl/);});
