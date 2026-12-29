// Normal-app candidate branch; disabled unless the explicit closed-build flag is set.
import {validLegacyEnvelope,boundedJson} from "./docs/web-interop-preview/legacy-envelope-reader-v2.mjs";
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const validRev=v=>Number.isSafeInteger(v)&&v>0;
const date=s=>typeof s==="string"&&Number.isFinite(Date.parse(s));
const exact=(o,keys)=>o&&typeof o==="object"&&!Array.isArray(o)&&Object.keys(o).length===keys.length&&keys.every(k=>Object.hasOwn(o,k));
const states=new Set(["saved","replayed","prepared","claimed","unknown","reconcile","settled","cancelled","turn_pending","round_pending","conflict","request_conflict","model_unavailable","unsupported_context","invalid","not_found","deleted","deleting","receipt_unconfirmed","consent_required","research_pending","reference_conflict","bucket_conflict","capacity","attachments_remaining","context_conflict","upload_pending","cleanup_pending","cleanup_required","cancelling","ready","consumed","received","pending","invalid_file","research_answer_pending","queued","running","failed","cancellation_pending","denied","response_ready"]);
export class SharedClientError extends Error{constructor(code){super(code);this.code=code;}}
function identity(s){try{if(!UUID.test(s?.user?.id)||typeof s.access_token!=="string")return null;const p=s.access_token.split(".")[1];const j=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(p.replace(/-/g,"+").replace(/_/g,"/")),c=>c.charCodeAt(0))));if(j.sub!==s.user.id||!UUID.test(j.session_id)||j.role!=="authenticated"||j.client_id!=null)return null;return {id:s.user.id,sid:j.session_id,token:s.access_token};}catch{return null;}}
function meta(x){return exact(x,["id","title","model","created_at","updated_at"])&&UUID.test(x.id)&&typeof x.title==="string"&&x.title.length>0&&Array.from(x.title).length<=200&&typeof x.model==="string"&&x.model.length>0&&Array.from(x.model).length<=120&&date(x.created_at)&&date(x.updated_at);}
function row(x){if(!x||!UUID.test(x.id)||!validRev(x.revision))return false;if(x.state==="active"){const {state,revision,...m}=x;return meta(m);}return ["deleting","deleted"].includes(x.state)&&exact(x,["id","state","revision"]);}
function state(x){if(!x||!states.has(x.state)||(x.revision!==undefined&&x.revision!==null&&!validRev(x.revision)))throw new SharedClientError("invalid_response");return x;}
function origin(url){const u=new URL(url);if(u.protocol!=="https:"||!/^([a-z0-9]{1,64})\.supabase\.co$/.test(u.hostname)||u.port||u.username||u.password||u.pathname!=="/"||u.search||u.hash)throw new SharedClientError("origin");return u.origin;}
const names={list:"ai_shared_chat_list_v2",detail:"ai_shared_chat_envelope_v3",metadata:"ai_shared_chat_metadata_v2",prepare:"ai_shared_turn_prepare_v2",status:"ai_shared_turn_status_v2",cancel:"ai_shared_turn_cancel_v2",delete:"ai_shared_delete_prepare_v2",turn:"ai_shared_turn_for_chat_v2",uploadPrepare:"ai_shared_upload_prepare_v2",uploadStatus:"ai_shared_upload_status_v2",uploadForChat:"ai_shared_upload_for_chat_v2",uploadCancel:"ai_shared_upload_cancel_prepare_v2",prepareFiles:"ai_shared_turn_prepare_files_v2",researchPrepare:"ai_shared_research_prepare_v2",researchPrepareFiles:"ai_shared_research_prepare_files_v2",multiBind:"ai_shared_multi_bridge_bind_v2",nativeUploadPrepare:"multi_041_upload_prepare_v3",nativeUploadStatus:"multi_041_upload_status_v2",nativeUploadForBranch:"multi_041_upload_for_branch_v2",nativePending:"multi_041_pending_uploads_v2",nativeCleanupPrepare:"multi_041_cleanup_prepare_v2",nativeCleanupForChat:"multi_041_cleanup_for_chat_v2"};
export async function createSharedHistoryClient(client,{enabled=false,baseUrl=client?.supabaseUrl,publishableKey=client?.supabaseKey,fetcher=globalThis.fetch,newId=()=>crypto.randomUUID(),onInvalidate=()=>{}}={}){
 if(enabled!==true)throw new SharedClientError("not_enabled");const base=origin(baseUrl);if(!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey))throw new SharedClientError("origin");
 async function session(){const r=await client.auth.getSession();if(r?.error)throw new SharedClientError("account_changed");return identity(r?.data?.session);}
 const original=await session();if(!original)throw new SharedClientError("account_changed");let closed=false;const pending=new Set();
 const same=s=>s&&s.id===original.id&&s.sid===original.sid;
 function invalidate(){if(closed)return;closed=true;for(const c of pending)c.abort();pending.clear();onInvalidate();}
 const sub=client.auth.onAuthStateChange?.((_event,s)=>{if(!same(identity(s)))invalidate();})?.data?.subscription;
 async function call(kind,args,edge=false){
  if(closed)throw new SharedClientError("account_changed");const s=await session();if(!same(s)){invalidate();throw new SharedClientError("account_changed");}
  const ctl=new AbortController();pending.add(ctl);const timer=setTimeout(()=>ctl.abort(),edge?120000:60000);
  try{
   const raw=edge==="storage"||edge==="nativeStorage",url=edge?base+"/functions/v1/"+(raw?(edge==="nativeStorage"?"shared-native-multi-storage":"shared-history-storage"):edge==="research"?"research":"genapi"):base+"/rest/v1/rpc/"+names[kind];
   const headers={apikey:publishableKey,Authorization:"Bearer "+s.token,"Content-Type":raw?"application/octet-stream":"application/json",Accept:"application/json",...(raw?{"x-ravdic-upload-batch":args.batch,"x-ravdic-upload-item":args.item}:{})};
   const response=await fetcher(url,{method:"POST",headers,body:raw?args.blob:JSON.stringify(edge?args:{p_expected:original.id,...args}),credentials:"omit",cache:"no-store",redirect:"error",signal:ctl.signal});if(response.status===401||response.status===403)throw new SharedClientError("denied");if(!response.ok)throw new SharedClientError("unavailable");const data=await boundedJson(response);if(closed||!same(await session())){invalidate();throw new SharedClientError("account_changed");}return data;
  }catch(e){if(e instanceof SharedClientError)throw e;throw new SharedClientError(closed?"account_changed":"unavailable");}finally{clearTimeout(timer);ctl.abort();pending.delete(ctl);}
 }
 const ensureId=id=>{if(!UUID.test(id))throw new SharedClientError("invalid");};
 async function listAll(){let after=null;const out=[];for(let i=0;i<251;i++){const x=await call("list",{p_after:after});if(!exact(x,["state","version","rows","next_after"])||x.state!=="ready"||x.version!==2||!Array.isArray(x.rows)||x.rows.length>20||!x.rows.every(row))throw new SharedClientError("invalid_response");let prev=after;for(const r of x.rows){if(prev&&r.id.toLowerCase()<=prev.toLowerCase())throw new SharedClientError("invalid_response");out.push(r);prev=r.id;}if(x.next_after===null)return out;if(x.rows.length!==20||x.next_after!==prev)throw new SharedClientError("invalid_response");after=prev;}throw new SharedClientError("capacity");}
 async function read(id,revision){ensureId(id);if(!validRev(revision))throw new SharedClientError("invalid");const x=await call("detail",{p_chat:id,p_revision:revision});if(x?.state==="ready"){if(!exact(x,["state","version","revision","envelope"])||x.version!==3||x.revision!==revision||!validLegacyEnvelope(x.envelope,original.id,id))throw new SharedClientError("invalid_response");return {state:"ready",revision,chat:x.envelope.chat,messages:x.envelope.messages};}if(x?.state==="empty"){if(!exact(x,["state","version","revision","chat"])||x.version!==3||x.revision!==revision||!meta(x.chat)||x.chat.id!==id)throw new SharedClientError("invalid_response");return {...x,messages:[]};}if(["unsupported_content","restore_limit","reference_conflict","integrity_conflict","conflict","deleting","deleted","not_found"].includes(x?.state))return x;throw new SharedClientError("invalid_response");}
 async function create(title,model){const id=newId(),rq=newId();ensureId(id);ensureId(rq);try{const x=state(await call("metadata",{p_chat:id,p_request:rq,p_revision:0,p_action:"create",p_title:title,p_model:model}));return {...x,id,request:rq};}catch(e){if(e.code==='account_changed'||e.code==='denied')throw e;try{const found=(await listAll()).find(x=>x.id===id&&x.state==='active');if(found)return {state:'saved',id,request:rq,revision:found.revision};}catch{}throw new SharedClientError('receipt_unconfirmed');}}
 async function rename(id,revision,title){ensureId(id);return state(await call("metadata",{p_chat:id,p_request:newId(),p_revision:revision,p_action:"rename",p_title:title,p_model:null}));}
 async function status(id,rq){ensureId(id);ensureId(rq);return state(await call("status",{p_chat:id,p_request:rq}));}
 async function send(id,revision,model,text,responseLength="long"){
  ensureId(id);const rq=newId(),mid=newId();ensureId(rq);ensureId(mid);let prepared;
  try{prepared=state(await call("prepare",{p_chat:id,p_request:rq,p_message:mid,p_revision:revision,p_model:model,p_text:text,p_response_length:responseLength}));}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;try{prepared=await status(id,rq);}catch{return {state:"receipt_unconfirmed",request:rq};}}
  if(prepared.state!=="prepared")return {...prepared,request:rq};
  try{return {...state(await call("edge",{action:"shared-chat-turn",chatId:id,requestId:rq},true)),request:rq,preparedConfirmed:true};}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;try{return {...await status(id,rq),request:rq,preparedConfirmed:true};}catch{return {state:"receipt_unconfirmed",request:rq,preparedConfirmed:true};}}
 }
 async function remove(id,revision,confirmed){ensureId(id);if(confirmed!==true)return {state:"consent_required"};const x=state(await call("delete",{p_chat:id,p_request:newId(),p_revision:revision,p_confirmed:true}));if(x.state!=="deleting"||!UUID.test(x.ticket))return x;try{return state(await call("edge",{action:"shared-delete-run",ticket:x.ticket},true));}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;return {state:"deleting",revision:x.revision};}}
 async function pendingTurn(id){ensureId(id);const r=state(await call("turn",{p_chat:id}));if(r.state!=="not_found"&&(!UUID.test(r.request)||!validRev(r.revision)))throw new SharedClientError("invalid_response");return r;}
 function batchResult(raw){const r=state(raw);if(["prepared","ready","consumed","cancelled","cancelling"].includes(r.state)){if(!UUID.test(r.batch)||!validRev(r.revision)||!Array.isArray(r.items)||r.items.length>4||new Set(r.items.map(i=>i.item)).size!==r.items.length||r.items.some(i=>!UUID.test(i.item)||typeof i.name!=="string"||!Number.isSafeInteger(i.size)||i.size<1||i.size>10485760||typeof i.mime!=="string"||!["pending","claimed","unknown","received","removed"].includes(i.state)))throw new SharedClientError("invalid_response");}return r;}
 async function uploadForChat(id){ensureId(id);return batchResult(await call("uploadForChat",{p_chat:id}));}
 async function uploadStatus(batch){ensureId(batch);return batchResult(await call("uploadStatus",{p_batch:batch}));}
 async function descriptors(files){if(!Array.isArray(files)||files.length<1||files.length>4)throw new SharedClientError("invalid");let total=0;const out=[];for(const f of files){if(!(f.blob instanceof Blob)||f.blob.size!==f.size||!Number.isSafeInteger(f.size)||f.size<1||f.size>10485760||typeof f.name!=="string"||typeof f.mime!=="string"||typeof f.ext!=="string"||(total+=f.size)>20971520)throw new SharedClientError("invalid");const sha256=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",await f.blob.arrayBuffer())),b=>b.toString(16).padStart(2,"0")).join("");out.push({name:f.name,mime:f.mime,ext:f.ext,size:f.size,sha256});}return out;}
 async function uploadFile(batch,item,blob){ensureId(batch);ensureId(item);if(!(blob instanceof Blob)||blob.size<1||blob.size>10485760)throw new SharedClientError("invalid");return state(await call("upload",{batch,item,blob},"storage"));}
 async function dispatchExact(id,rq){try{return {...state(await call("edge",{action:"shared-chat-turn",chatId:id,requestId:rq},true)),request:rq,preparedConfirmed:true};}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;try{return {...await status(id,rq),request:rq,preparedConfirmed:true};}catch{return {state:"receipt_unconfirmed",request:rq,preparedConfirmed:true};}}}
 async function sendFiles(id,revision,model,text,files,{useExisting=false,researchMode=null,confirmed=false}={}){
  const combined=researchMode!==null;
  if(combined){
   if(confirmed!==true)return {state:"consent_required"};
   if(!["web","deep"].includes(researchMode)||typeof text!=="string"||Array.from(text.trim()).length<1||Array.from(text.trim()).length>500)return {state:"invalid"};
   if(!["chatgpt","deepseek","gemini","gpt-6-sol","deepseek-v4-1-flash","gemini-3-7-flash"].includes(model))return {state:"model_unavailable"};
  }
  ensureId(id);let batch=await uploadForChat(id);const list=files??[];
  if(batch.state==="not_found"){
   const manifest=await descriptors(list),rq=newId();const args={p_chat:id,p_request:rq,p_revision:revision,p_files:manifest};
   try{batch=batchResult(await call("uploadPrepare",args));}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;batch=batchResult(await call("uploadPrepare",args));}
  }else if(batch.state==="ready"&&!useExisting)return {state:"upload_pending",batch:batch.batch,revision:batch.revision};
  if(batch.state==="prepared"){
   if(list.length!==batch.items.length||batch.items.some((i,n)=>i.name!==list[n].name||i.mime!==list[n].mime||i.size!==list[n].size))return {state:"upload_pending",batch:batch.batch,revision:batch.revision};
   for(let i=0;i<batch.items.length;i++){const item=batch.items[i];if(item.state==="received")continue;let r;try{r=await uploadFile(batch.batch,item.item,list[i].blob);}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;return {state:"upload_pending",batch:batch.batch,revision:batch.revision};}if(r.state!=="received")return {state:"upload_pending",batch:batch.batch,revision:batch.revision};}
   batch=await uploadStatus(batch.batch);
  }
  if(batch.state!=="ready")return {...batch,state:batch.state==="cancelling"?"upload_pending":batch.state};
  const rq=newId(),mid=newId(),binding={p_chat:id,p_request:rq,p_message:mid,p_revision:batch.revision,p_model:model,p_batch:batch.batch};let prepared;
  try{prepared=state(await (combined?call("researchPrepareFiles",{...binding,p_query:text.trim(),p_mode:researchMode,p_confirmed:true}):call("prepareFiles",{...binding,p_text:text})));}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;try{prepared=await status(id,rq);}catch{return {state:"receipt_unconfirmed",request:rq};}}
  if(combined){
   if(prepared.state!=="research_pending")return {...prepared,request:rq};
   try{return {...await startResearch(id,rq),preparedConfirmed:true};}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;return {state:"research_pending",request:rq,preparedConfirmed:true};}
  }
  if(prepared.state!=="prepared")return {...prepared,request:rq};
  return await dispatchExact(id,rq);
 }
 async function cancelUpload(batch,confirmed){ensureId(batch);if(confirmed!==true)return {state:"consent_required"};const r=state(await call("uploadCancel",{p_batch:batch,p_confirmed:true}));if(r.state!=="cancelling")return r;try{return state(await call("edge",{action:"shared-upload-cleanup",batch},true));}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;return {state:"cancelling",revision:r.revision};}}
 async function startResearch(id,rq){ensureId(id);ensureId(rq);const r=state(await call("research",{action:"shared-start",chatId:id,requestId:rq},"research"));if(r.researchId!=null&&!UUID.test(r.researchId))throw new SharedClientError("invalid_response");return {...r,request:rq};}
 async function prepareResearch(id,revision,model,text,mode,confirmed){
  if(confirmed!==true)return {state:"consent_required"};ensureId(id);const rq=newId(),mid=newId();let prepared;
  try{prepared=state(await call("researchPrepare",{p_chat:id,p_request:rq,p_message:mid,p_revision:revision,p_model:model,p_query:text,p_mode:mode,p_confirmed:true}));}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;try{prepared=await status(id,rq);}catch{return {state:"receipt_unconfirmed",request:rq};}}
  if(prepared.state!=="research_pending")return {...prepared,request:rq};
  try{return {...await startResearch(id,rq),preparedConfirmed:true};}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;return {state:"research_pending",request:rq,preparedConfirmed:true};}
 }
 async function finishResearch(id,rq){ensureId(id);ensureId(rq);const r=state(await call("research",{action:"shared-ready",chatId:id,requestId:rq},"research"));if(!["research_answer_pending","prepared"].includes(r.state))return {...r,request:rq};return await dispatchExact(id,rq);}
 async function cancelTurn(id,turn,confirmed){ensureId(id);ensureId(turn.request);if(confirmed!==true)return {state:"consent_required"};return state(await (turn.researchMode?call("research",{action:"shared-cancel",chatId:id,requestId:turn.request,confirmed:true},"research"):call("cancel",{p_chat:id,p_request:turn.request,p_revision:turn.revision,p_confirmed:true})));}
 const richModels=new Set(["gpt-6-sol","deepseek-v4-1-flash","gemini-3-7-flash"]);
 function nativeBatch(r){
  if(!r||!["not_found","prepared","ready","consumed","cancelling","cancelled","upload_pending","request_conflict","model_unavailable","invalid","conflict"].includes(r.state))throw new SharedClientError("invalid_response");
  if(!["prepared","ready","consumed","cancelling","cancelled"].includes(r.state))return r;
  if(![r.batch,r.chatId,r.branchId,r.roundId].every(v=>UUID.test(v))||!Array.isArray(r.modelIds)||r.modelIds.length>3||r.modelIds.some(x=>!richModels.has(x))||new Set(r.modelIds).size!==r.modelIds.length||!Array.isArray(r.items)||r.items.length>4||new Set(r.items.map(i=>i.item)).size!==r.items.length||r.items.some(i=>!UUID.test(i.item)||typeof i.name!=="string"||i.name.length>255||typeof i.mime!=="string"||!Number.isSafeInteger(i.size)||i.size<1||i.size>10485760||!["pending","claimed","unknown","received"].includes(i.state)))throw new SharedClientError("invalid_response");
  return r;
 }
 async function nativeUploadForBranch(chatId,branchId){ensureId(chatId);ensureId(branchId);return nativeBatch(await call("nativeUploadForBranch",{p_chat:chatId,p_branch:branchId}));}
 async function nativePendingUploads(){let after=null;const out=[],seen=new Set();for(let n=0;n<101;n++){const r=await call("nativePending",{p_after:after,p_limit:20});if(r?.state!=="ready"||!Array.isArray(r.rows)||r.rows.length>20)throw new SharedClientError("invalid_response");for(const v of r.rows){const b=nativeBatch(v);if(!["prepared","ready","cancelling"].includes(b.state)||seen.has(b.batch))throw new SharedClientError("invalid_response");seen.add(b.batch);out.push(b);}if(r.next_after==null)return out;if(!UUID.test(r.next_after)||r.next_after!==r.rows.at(-1)?.batch||r.next_after===after)throw new SharedClientError("invalid_response");after=r.next_after;}throw new SharedClientError("invalid_response");}
 async function nativeUploadPrepare(chatId,branchId,roundId,request,files,models){
  [chatId,branchId,roundId,request].forEach(ensureId);
  if(!Array.isArray(models)||models.length<2||models.length>3||new Set(models).size!==models.length||models.some(x=>!richModels.has(x)))return {state:"model_unavailable"};
  const manifest=await descriptors(files),args={p_chat:chatId,p_branch:branchId,p_round:roundId,p_request:request,p_files:manifest,p_models:models};
  let r;try{r=nativeBatch(await call("nativeUploadPrepare",args));}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;r=nativeBatch(await call("nativeUploadPrepare",args));}
  if(r.batch&&(r.chatId!==chatId||r.branchId!==branchId||r.roundId!==roundId||JSON.stringify(r.modelIds)!==JSON.stringify(models)))throw new SharedClientError("invalid_response");return r;
 }
 async function nativeUploadStatus(batch){ensureId(batch);return nativeBatch(await call("nativeUploadStatus",{p_batch:batch}));}
 async function nativeUploadReady(batch,files=[]){
  ensureId(batch);let b=await nativeUploadStatus(batch);if(b.state!=="prepared")return b;
  if(!Array.isArray(files)||files.length!==b.items.length||b.items.some((i,n)=>i.name!==files[n].name||i.mime!==files[n].mime||i.size!==files[n].size))return {...b,state:"upload_pending"};
  for(let n=0;n<b.items.length;n++){const i=b.items[n],f=files[n];if(i.state==="received")continue;if(!(f.blob instanceof Blob)||f.blob.size!==i.size)throw new SharedClientError("invalid");let r;try{r=state(await call("upload",{batch,item:i.item,blob:f.blob},"nativeStorage"));}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;return {...b,state:"upload_pending"};}if(r.state!=="received")return {...b,state:"upload_pending"};}return await nativeUploadStatus(batch);
 }
 async function nativeCleanupForChat(chat){ensureId(chat);const r=state(await call("nativeCleanupForChat",{p_chat:chat}));if(r.ticket!=null&&!UUID.test(r.ticket))throw new SharedClientError("invalid_response");return r;}
 async function nativeCleanupPrepare(chat,batch,request,confirmed){ensureId(chat);ensureId(request);if(batch!==null)ensureId(batch);if(confirmed!==true)return {state:"consent_required"};const args={p_chat:chat,p_batch:batch,p_request:request,p_kind:batch?"batch":"chat",p_confirmed:true};let r;try{r=state(await call("nativeCleanupPrepare",args));}catch(e){if(e.code==="account_changed"||e.code==="denied")throw e;r=await nativeCleanupForChat(chat);}if(r.ticket!=null&&!UUID.test(r.ticket))throw new SharedClientError("invalid_response");return r;}
 async function nativeCleanupRun(ticket){ensureId(ticket);return state(await call("edge",{action:"multi-cleanup-run",clientControlsVersion:1,ticket},true));}
 async function nativeMulti(body){if(!body||!["multi-capabilities","multi-list","multi-restore","multi-restore-rich","multi-create","multi-create-with-attachments","multi-cleanup-run","multi-status","multi-advance","multi-stop","multi-resume","multi-skip","multi-retry","multi-reconcile","multi-rename","multi-pin","multi-delete"].includes(body.action))throw new SharedClientError("invalid");return await call("edge",body,true);}
 async function bindMulti(id,confirmed){ensureId(id);if(confirmed!==true)return {state:"consent_required"};const r=await call("multiBind",{p_chat:id,p_confirmed:true});if(!r||!["active","deleted","consent_required","not_found","conflict","unsupported_metadata","unsupported_content"].includes(r.state))throw new SharedClientError("invalid_response");if(r.state==="active"&&(!UUID.test(r.chatId)||!UUID.test(r.branchId)||r.chatId!==id))throw new SharedClientError("invalid_response");return r;}
 async function compareText(model,prompt,request,responseLength="long"){ensureId(request);return state(await call("edge",{action:"shared-compare-chat",requestId:request,model,messages:[{role:"user",content:prompt}],responseLength},true));}
 return Object.freeze({listAll,read,create,rename,send,status,remove,pendingTurn,uploadForChat,sendFiles,cancelUpload,prepareResearch,startResearch,finishResearch,dispatchExact,cancelTurn,nativeMulti,bindMulti,compareText,nativeUploadForBranch,nativePendingUploads,nativeUploadPrepare,nativeUploadStatus,nativeUploadReady,nativeCleanupForChat,nativeCleanupPrepare,nativeCleanupRun,close(){invalidate();sub?.unsubscribe();}});
}
