// Owner-only v1 controls. No production deployment or paid test is implied.
// The authenticated user id is supplied exclusively by the gateway's validated JWT.
import {createMemoryStore} from "./multi-memory-store.mjs";
import {selectMemory} from "./multi-memory.mjs";
import {participantMessages} from "./multi-plan.mjs";
import {canonicalNativeProjectContext,canonicalProjectSelection,sameProjectSelection} from "./native-project-context.mjs";
import {correctedModelMatches} from "./text-catalog.mjs";
const safeRef=v=>typeof v==="string"&&/^[A-Za-z0-9._:/-]{1,160}$/.test(v)?v:null;
const allowed=(env,u)=>env("GENAPI_MULTI_OWNER_DIRECT")==="true"&&(env("GENAPI_MULTI_PILOT_USER_IDS")||"").split(",").map(x=>x.trim()).includes(u);
export class MultiControlError extends Error {
 constructor(code,status=409){super(code);this.code=code;this.status=status;}
}
const storageError=error=>{
 const msg=String(error?.message||"");
 if(/^(chat_scope|branch_scope|round_conflict|round_pending|invalid_chats)$/.test(msg))return new MultiControlError(msg,msg.includes("scope")?404:409);
 if(msg.startsWith("native project history"))return new MultiControlError("client_upgrade_required",409);
 if(msg.startsWith("native research history"))return new MultiControlError("client_upgrade_required",409);
 if(msg.startsWith("native attachment"))return new MultiControlError("attachment_unavailable",409);
 return new MultiControlError("storage_unavailable",503);
};
export const roundMap=r=>r?{
 id:r.id,userId:r.user_id,chatId:r.chat_id,branchId:r.branch_id,plan:r.plan,previous:r.previous,
 replies:(r.replies||[]).map((v,i)=>({...v,index:Number.isInteger(v.index)?v.index:i})),
 status:r.status,attemptId:r.attempt_id,reason:r.reason,steps:r.steps,currentIndex:r.step_cursor,
 stopRequested:r.stop_requested===true,createdAt:r.created_at??null,updatedAt:r.updated_at
}:null;
// Signed Android 0.4.0 understands replies only as a contiguous participant prefix.
// Never invent a reply or allow that client to advance a round after a skip.
export function assertLegacyRound(round) {
 const replies=round?.replies,participants=round?.plan?.participants;
 if(roundRequiresProjectHistory(round)||roundRequiresResearchHistory(round)||round?.plan?.discussionMode==="independent"||round?.plan?.attachments!==undefined||round?.previous?.some?.(x=>Array.isArray(x.attachments)&&x.attachments.length)||!Array.isArray(replies)||!Array.isArray(participants)||!["ready","claimed","completed","stopped","settlement_unknown"].includes(round.status)||
   round.currentIndex!==replies.length||replies.length>participants.length||
   replies.some((r,i)=>!r||r.modelId!==participants[i]?.modelId||typeof r.text!=="string"||(r.index!==undefined&&r.index!==i))||
   round.steps?.some(step=>step.status==="skipped"))throw new MultiControlError("client_upgrade_required",409);
}
export const roundRequiresResearchHistory=r=>r?.plan?.researchMode!==undefined||r?.previous?.some?.(x=>x.research_job_id!=null||Array.isArray(x.citations)&&x.citations.length>0)===true;
export const roundRequiresProjectHistory=r=>r?.plan?.projectContext!==undefined||r?.previous?.some?.(x=>x.project_context!=null)===true;
export function publicRoundForClient(round,legacy,researchHistoryVersion=0,projectHistoryVersion=0) {
 if(legacy)assertLegacyRound(round);
 if(roundRequiresResearchHistory(round)&&researchHistoryVersion!==1)throw new MultiControlError("client_upgrade_required",409);
 if(roundRequiresProjectHistory(round)&&projectHistoryVersion!==1)throw new MultiControlError("client_upgrade_required",409);
 return publicRound(round);
}
export function publicRound(r){
 const step=r.steps?.[r.currentIndex],failed=r.status==="stopped"&&step?.status==="failed";
 return {id:r.id,chatId:r.chatId,branchId:r.branchId,participants:r.plan.participants,prompt:r.plan.prompt,...(r.plan.projectContext===undefined?{}:{projectContext:canonicalNativeProjectContext(r.plan.projectContext)}),discussionMode:r.plan.discussionMode??"sequential",...(Array.isArray(r.plan.attachments)?{attachments:r.plan.attachments}:{}),...(r.plan.researchMode?{researchMode:r.plan.researchMode}:{}),...(r.researchId?{researchId:r.researchId,researchStatus:r.researchStatus,researchCancelRequested:r.researchCancelRequested===true,...(r.researchCancelState?{researchCancelState:r.researchCancelState}:{})}:{}),
 createdAt:r.createdAt,updatedAt:r.updatedAt,status:r.status,replies:r.replies,reason:r.reason??null,
 steps:r.steps,currentIndex:r.currentIndex,stopRequested:r.stopRequested,
 canResume:r.status==="stopped"&&r.reason==="owner_stopped"&&r.researchCancelRequested!==true&&!(["cancelled","failed","unknown"].includes(r.researchStatus)),
 canRetry:failed,canSkip:failed,canReconcile:r.status==="settlement_unknown"&&step?.status==="unknown"};
}
export function createOwnerRuntime041(client,env) {
 const guard=u=>{if(!allowed(env,u))throw new MultiControlError("multi_denied",403);};
 async function rpc(name,args){let result;try{result=await client.rpc(name,args);}catch{throw new MultiControlError("storage_unavailable",503);}if(result.error)throw storageError(result.error);return result.data;}
 async function transition(id,user,action,result={},attempt=null){
  guard(user);
  const rows=await rpc("multi_041_step",{p_round:id,p_user:user,p_action:action,p_attempt:attempt,p_result:result});
  return Array.isArray(rows)&&rows.length===1?roundMap(rows[0]):null;
 }
 const store={
  load:(id,u)=>transition(id,u,"status"),
  claim:async(id,u,index)=>transition(id,u,"claim",{index}),
  sent:(id,u,attempt)=>transition(id,u,"sent",{},attempt),
  receive:(id,u,attempt,result)=>transition(id,u,"receive",result,attempt),
  finish:(id,u,attempt)=>transition(id,u,"finish",{},attempt),
  fail:(id,u,attempt,unknown,details)=>transition(id,u,unknown?"unknown":"failed",details,attempt)
 };
 return {
  controlsVersion:1,version:async()=>await rpc('multi_041_version',{})===1,store,memoryStore:createMemoryStore(client,{scopedEnabled:env("GENAPI_MULTI_SCOPED_MEMORY_V3")==="true"}),authorize:async({round})=>allowed(env,round.userId),
  async createRound({userId,chatId,branchId,roundId,plan}){
   guard(userId);
   await rpc("multi_041_create",{p_user:userId,p_chat:chatId,p_branch:branchId,p_round:roundId,p_plan:plan});
   const round=await store.load(roundId,userId);
   if(!round||round.chatId!==chatId||round.branchId!==branchId)throw new MultiControlError("round_scope_mismatch",404);
   return round;
  },

  async projectCapabilities({userId,session,aal}){
   guard(userId);const r=await rpc("multi_041_project_capabilities_v4",{p_owner:userId,p_session:session,p_aal:aal});
   if(r?.projectHistoryVersion!==1||typeof r.nativeProject!=="boolean")throw new MultiControlError("storage_unavailable",503);return r;
  },
  async requiresProjectHistory({userId,chatId,branchId}){
   guard(userId);const r=await rpc("multi_041_project_history_required_v4",{p_user:userId,p_chat:chatId,p_branch:branchId});if(typeof r!=="boolean")throw new MultiControlError("storage_unavailable",503);return r;
  },
  async createRoundProject({userId,session,aal,chatId,branchId,roundId,projectId,workspaceRevision,selection=null,batch=null,mode=null,plan,confirmed}){
   guard(userId);if(confirmed!==true||plan?.projectContext!==undefined||plan?.attachments!==undefined||plan?.researchMode!==undefined)throw new MultiControlError("invalid_round");
   if(selection!==null)canonicalProjectSelection(selection);
   const result=await rpc(selection===null?"multi_041_create_project_v4":"multi_041_create_project_v5",{p_owner:userId,p_session:session,p_aal:aal,p_chat:chatId,p_branch:branchId,p_round:roundId,p_project:projectId,p_workspace_revision:workspaceRevision,...(selection===null?{}:{p_selection:selection}),p_plan:plan,p_batch:batch,p_mode:mode,p_confirmed:true});
   if(!["created","replayed"].includes(result?.state)){if(["workspace_conflict","request_conflict","not_found","reference_conflict","capacity","deleting","consent_required","invalid"].includes(result?.state))throw new MultiControlError(result.state,409);throw new MultiControlError("storage_unavailable",503);}
   const round=await store.load(roundId,userId);
   if(result.roundId!==roundId||result.projectId!==projectId||result.workspaceRevision!==workspaceRevision||!round||round.userId!==userId||round.chatId!==chatId||round.branchId!==branchId||round.plan.prompt!==plan.prompt||round.plan.projectContext?.project?.id!==projectId||round.plan.projectContext?.workspaceRevision!==workspaceRevision||(mode!==null?round.plan.researchMode!==mode||typeof result.researchId!=="string":round.plan.researchMode!==undefined)||(batch!==null?!Array.isArray(round.plan.attachments)||round.plan.attachments.length<1:round.plan.attachments!==undefined))throw new MultiControlError("round_scope_mismatch",404);
   canonicalNativeProjectContext(round.plan.projectContext);if(selection===null?round.plan.projectContext.version!==3:round.plan.projectContext.version!==4||!sameProjectSelection(round.plan.projectContext.selection,selection))throw new MultiControlError("round_scope_mismatch",404);
   return {...round,...(mode!==null?{researchId:result.researchId,researchStatus:result.researchStatus}:{})};
  },
  async restoreProjectMessages({userId,session,aal,chatId,branchId,before=null}){
   guard(userId);const rows=await rpc("multi_041_restore_project_v4",{p_owner:userId,p_session:session,p_aal:aal,p_chat:chatId,p_branch:branchId,p_before:before,p_limit:21});
   if(!Array.isArray(rows)||rows.some(r=>!Array.isArray(r.attachments)||r.attachments.length>4||!Array.isArray(r.citations)||r.citations.length>60||r.research_job_id==null&&r.citations.length||r.project_context!=null&&r.role!=="user"))throw new MultiControlError("storage_unavailable",503);
   const messages=[];let bytes=0;
   for(const row of rows.slice(0,20)){if(row.project_context!=null)canonicalNativeProjectContext(row.project_context);const cost=new TextEncoder().encode(JSON.stringify(row)).length;if(messages.length&&bytes+cost>420000)break;messages.push(row);bytes+=cost;}
   return {messages,nextBefore:rows.length>messages.length?messages.at(-1)?.sequence_no??null:null};
  },
  async createRoundResearch({userId,session,aal,chatId,branchId,roundId,batch=null,plan,query,mode,confirmed}){
   guard(userId);if(confirmed!==true||plan?.attachments!==undefined||plan?.researchMode!==undefined)throw new MultiControlError("invalid_round");
   const result=await rpc("multi_041_create_research_v2",{p_owner:userId,p_session:session,p_aal:aal,p_chat:chatId,p_branch:branchId,p_round:roundId,p_batch:batch,p_plan:plan,p_query:query,p_mode:mode,p_confirmed:true});
   const round=await store.load(roundId,userId);
   if(result?.roundId!==roundId||typeof result.researchId!=="string"||!round||round.userId!==userId||round.chatId!==chatId||round.branchId!==branchId||round.plan.researchMode!==mode)throw new MultiControlError("round_scope_mismatch",404);
   return {...round,researchId:result.researchId,researchStatus:result.researchStatus};
  },
  async claimResearchAnswer({userId,session,aal,roundId,attemptId,jobId,modelId}){
   guard(userId);return await rpc("multi_041_research_answer_claim_v2",{p_owner:userId,p_session:session,p_aal:aal,p_round:roundId,p_attempt:attemptId,p_job:jobId,p_model:modelId});
  },
  async cancelResearch({userId,session,aal,roundId,confirmed}){
   guard(userId);if(confirmed!==true)throw new MultiControlError("consent_required",400);
   const result=await rpc("multi_041_research_cancel_v2",{p_owner:userId,p_session:session,p_aal:aal,p_round:roundId,p_confirmed:true});
   if(!["stopped","cancellation_pending"].includes(result?.state)||typeof result.researchId!=="string")throw new MultiControlError("control_conflict",409);
   const round=await store.load(roundId,userId),research=await rpc("multi_041_research_status_v2",{p_owner:userId,p_session:session,p_aal:aal,p_round:roundId});
   if(!round||round.userId!==userId||round.id!==roundId||research?.researchId!==result.researchId)throw new MultiControlError("round_scope_mismatch",404);
   return {...round,...research,researchCancelState:result.state};
  },
  async researchStatus({userId,session,aal,roundId}){
   guard(userId);return await rpc("multi_041_research_status_v2",{p_owner:userId,p_session:session,p_aal:aal,p_round:roundId});
  },
  async requiresResearchHistory({userId,chatId,branchId}){
   guard(userId);const r=await rpc("multi_041_research_history_required_v3",{p_user:userId,p_chat:chatId,p_branch:branchId});
   if(typeof r!=="boolean")throw new MultiControlError("storage_unavailable",503);return r;
  },
  async researchCapabilities({userId,session,aal}){
   guard(userId);const r=await rpc("multi_041_research_capabilities_v3",{p_owner:userId,p_session:session,p_aal:aal});
   if(r?.researchHistoryVersion!==1||typeof r.nativeResearch!=="boolean"||!Array.isArray(r.researchModels)||r.researchModels.some(x=>!["gpt-6-sol","gemini-3-7-flash","deepseek-v4-1-flash"].includes(x)))throw new MultiControlError("storage_unavailable",503);return r;
  },
  async restoreResearchMessages({userId,session,aal,chatId,branchId,before=null}){
   guard(userId);const rows=await rpc("multi_041_restore_research_v3",{p_owner:userId,p_session:session,p_aal:aal,p_chat:chatId,p_branch:branchId,p_before:before,p_limit:21});
   if(!Array.isArray(rows)||rows.some(r=>!Array.isArray(r.attachments)||!Array.isArray(r.citations)||r.citations.length>60||r.research_job_id==null&&r.citations.length))throw new MultiControlError("storage_unavailable",503);
   const messages=[];let bytes=0;
   for(const row of rows.slice(0,20)){const cost=new TextEncoder().encode(JSON.stringify(row)).length;if(messages.length&&bytes+cost>420000)break;messages.push(row);bytes+=cost;}
   return {messages,nextBefore:rows.length>messages.length?messages.at(-1)?.sequence_no??null:null};
  },
  async richCapabilities({userId,session,aal}){
   guard(userId);const r=await rpc("multi_041_rich_capabilities_v2",{p_owner:userId,p_session:session,p_aal:aal});
   if(r?.richHistoryVersion!==1||r?.nativeCleanupVersion!==1||typeof r.richAttachments!=="boolean")throw new MultiControlError("storage_unavailable",503);
   return r;
  },
  async proveHistoricalAttachment({userId,session,aal,chatId,branchId,roundId,attemptId,originMessageId,file}){
   guard(userId);return await rpc("multi_041_context_attachment_proof_v2",{p_owner:userId,p_session:session,p_aal:aal,p_chat:chatId,p_branch:branchId,p_round:roundId,p_attempt:attemptId,p_origin:originMessageId,p_path:file.path,p_name:file.name,p_mime:file.mime,p_size:file.size});
  },
  async restoreRichMessages({userId,chatId,branchId,before=null}){
   guard(userId);const rows=await rpc("multi_041_restore_rich_v2",{p_user:userId,p_chat:chatId,p_branch:branchId,p_before:before,p_limit:21});
   if(!Array.isArray(rows)||rows.some(row=>!Array.isArray(row.attachments)||row.attachments.length>4))throw new MultiControlError("storage_unavailable",503);
   const messages=[];let bytes=0;
   for(const row of rows.slice(0,20)){const cost=new TextEncoder().encode(JSON.stringify(row)).length;if(messages.length&&bytes+cost>420000)break;messages.push(row);bytes+=cost;}
   return {messages,nextBefore:rows.length>messages.length?messages.at(-1)?.sequence_no??null:null};
  },
  async authorizeCleanup({userId,session,aal,ticket}){
   guard(userId);return await rpc("multi_041_cleanup_authorize_v2",{p_owner:userId,p_session:session,p_aal:aal,p_ticket:ticket})===true;
  },
  async createRoundWithAttachments({userId,session,aal,chatId,branchId,roundId,batch,plan}){
   guard(userId);
   if(plan?.attachments!==undefined)throw new MultiControlError("invalid_round");
   const id=await rpc("multi_041_create_with_attachments_v2",{p_owner:userId,p_session:session,p_aal:aal,p_chat:chatId,p_branch:branchId,p_round:roundId,p_batch:batch,p_plan:plan});
   if(id!==roundId)throw new MultiControlError("round_scope_mismatch",404);
   const round=await store.load(roundId,userId);
   if(!round||round.userId!==userId||round.chatId!==chatId||round.branchId!==branchId||!Array.isArray(round.plan?.attachments)||round.plan.attachments.length<1||round.plan.attachments.length>4)throw new MultiControlError("round_scope_mismatch",404);
   return round;
  },
  async proveAttachment({userId,session,aal,chatId,branchId,roundId,attemptId,file}){
   guard(userId);return await rpc("multi_041_attachment_proof_v2",{p_owner:userId,p_session:session,p_aal:aal,p_chat:chatId,p_branch:branchId,p_round:roundId,p_attempt:attemptId,p_path:file.path,p_name:file.name,p_mime:file.mime,p_size:file.size});
  },
  async listChats(userId,{query="",cursor=null,limit=20}={}){
   guard(userId);
   const rows=await rpc("multi_041_list",{p_user:userId,p_query:query,p_before:cursor?.updatedAt??null,p_chat:cursor?.chatId??null,p_branch:cursor?.branchId??null,p_pinned:cursor?.pinned??null,p_limit:limit+1});
   if(!Array.isArray(rows))throw new MultiControlError("storage_unavailable",503);
   const chats=rows.slice(0,limit),last=chats.at(-1);
   return {chats,nextCursor:rows.length>limit&&last?{updatedAt:last.updated_at,chatId:last.chat_id,branchId:last.branch_id,pinned:last.pinned}:null};
  },
  async restoreMessages({userId,chatId,branchId,before=null}){
   guard(userId);
   const rows=await rpc("multi_041_restore",{p_user:userId,p_chat:chatId,p_branch:branchId,p_before:before,p_limit:21});
   if(!Array.isArray(rows))throw new MultiControlError("storage_unavailable",503);
   // Bound pages by both count and transport bytes; never truncate message content.
   const messages=[];let bytes=0;
   for(const row of rows.slice(0,20)){const cost=new TextEncoder().encode(JSON.stringify(row)).length;if(messages.length&&bytes+cost>420000)break;messages.push(row);bytes+=cost;}
   return {messages,nextBefore:rows.length>messages.length?messages.at(-1)?.sequence_no??null:null};
  },
  async control({userId,roundId,action,expectedIndex}){
   guard(userId);
   const result=await transition(roundId,userId,action,Number.isInteger(expectedIndex)?{index:expectedIndex}:{});
   if(result)return result;
   // For stale controls, return authoritative state without accidentally applying it to next step.
   const current=await store.load(roundId,userId);
   if(!current)throw new MultiControlError("round_not_found",404);
   if(Number.isInteger(expectedIndex)&&current.currentIndex!==expectedIndex)return current;
   throw new MultiControlError("control_conflict");
  },
  async metadata({userId,chatId,action,title=null,pinned=null}){
   guard(userId);if(await rpc("multi_041_metadata",{p_user:userId,p_chat:chatId,p_action:action,p_title:title,p_pinned:pinned})!==true)throw new MultiControlError("chat_not_found",404);
   return {ok:true};
  },
  async deleteChats(userId,chatIds){
   guard(userId);const n=await rpc("multi_041_delete",{p_user:userId,p_chats:chatIds});
   if(!Number.isInteger(n))throw new MultiControlError("storage_unavailable",503);return {ok:true,deleted:n};
  }
 };
}
// Explicitly classify known no-answer rejections, not all HTTP errors. A provider charge
// cannot be inferred merely from a rejection; only a deliberate user action may retry.
const rejectedCodes=new Set([400,401,402,403,404,415,422,429]);
const unknown=(reason,extras={})=>({ok:false,unknown:true,reason,...extras});
const known=(reason,extras={})=>({ok:false,unknown:false,reason,...extras});
// GenAPI's current model cards use max_tokens. Keep the existing server cap;
// never remove it or send a second provider call as a fallback.
export function chatCompletionLimit(modelId,limit){
 if(!Number.isSafeInteger(limit)||limit<1||limit>2048)throw new Error("invalid_completion_limit");
 return {max_tokens:limit};
}
// Never persist upstream text, arbitrary codes, request bodies, or prompt excerpts.
// Only fixed categories from known validation parameters/statuses are retained.
function rejectionReason(httpStatus,data){
 const e=data?.error;
 const param=typeof e?.param==="string"?e.param:typeof data?.param==="string"?data.param:"";
 const code=typeof e?.code==="string"?e.code:typeof data?.code==="string"?data.code:"";
 const msg=typeof e?.message==="string"?e.message.slice(0,1200):typeof data?.message==="string"?data.message.slice(0,1200):typeof e==="string"?e.slice(0,1200):"";
 const validation=data?.errors_validation??data?.errors;
 const fields=validation&&typeof validation==="object"&&!Array.isArray(validation)?Object.keys(validation).slice(0,100):[];
 const fieldMatches=name=>param===name||fields.includes(name)||fields.some(k=>k.startsWith(name+"."));
 if(httpStatus===400||httpStatus===422){
  if(fieldMatches("max_tokens")||(/unsupported parameter|not supported|deprecated|use instead/i.test(msg)&&/(?:^|[^a-z_])max_tokens(?:[^a-z_]|$)/i.test(msg)))return "provider_unsupported_max_tokens";
  if(fieldMatches("max_completion_tokens")||(/unsupported parameter|not supported|invalid/i.test(msg)&&/(?:^|[^a-z_])max_completion_tokens(?:[^a-z_]|$)/i.test(msg)))return "provider_completion_limit_rejected";
  if(fieldMatches("model")||["model_not_found","invalid_model","unsupported_model"].includes(code)||/(?:model|модель).{0,80}(?:not found|does not exist|not supported|не найден|не поддерживается)/i.test(msg))return "provider_model_rejected";
  if(fieldMatches("messages")||param.startsWith("messages["))return "provider_messages_rejected";
 }
 if(httpStatus===402||["insufficient_quota","insufficient_balance"].includes(code))return "provider_quota_rejected";
 if(httpStatus===401||httpStatus===403)return "provider_auth_rejected";
 if(httpStatus===429)return "provider_rate_limited";
 return "provider_rejected";
}
const safeUsage=v=>{
 if(!v||typeof v!=="object")return null;
 const out={};for(const k of ["prompt_tokens","completion_tokens","total_tokens","input_tokens","output_tokens","cached_tokens"]){
  const n=v[k];if(Number.isSafeInteger(n)&&n>=0)out[k]=n;
 }
 for(const k of ["prompt_tokens_details","completion_tokens_details"]){
  if(v[k]&&typeof v[k]==="object"){
   const de={};for(const x of ["cached_tokens","reasoning_tokens","audio_tokens"]){if(Number.isSafeInteger(v[k][x])&&v[k][x]>=0)de[x]=v[k][x];}
   if(Object.keys(de).length)out[k]=de;
  }
 }
 return Object.keys(out).length?out:null;
};
// Exact slug or exact known provider-qualified slug. Never accept a renamed model or
// related variant (e.g. Terra Pro). Namespaces are fixed, not arbitrary.
export function classifyReply(response, data, {modelId,slug,family}){
 let providerRef=safeRef(typeof data?.request_id==="number"?String(data.request_id):data?.request_id)??safeRef(data?.id)??safeRef(response?.headers?.get?.("x-request-id"));
 const httpStatus=response?.status;
 const reportedModel=safeRef(data?.model);
 if(!response?.ok){
  const extras={providerRef,httpStatus,reportedModel};
  const acceptedIndication=data?.request_id!=null||["processing","success","pending"].includes(data?.status);
  return rejectedCodes.has(httpStatus)&&!acceptedIndication?known(rejectionReason(httpStatus,data),extras):unknown("provider_http_unknown",extras);
 }
 if(!data||typeof data!=="object")return unknown("invalid_provider_response",{providerRef,httpStatus});
 if(reportedModel!==slug&&reportedModel!==family+"/"+slug&&!correctedModelMatches(reportedModel,slug,family))return unknown("model_mismatch",{providerRef,httpStatus,reportedModel});
 if(!Array.isArray(data.choices)||data.choices.length!==1)return unknown("invalid_provider_response",{providerRef,httpStatus,reportedModel});
 const m=data.choices[0]?.message;
 if(!m||m.tool_calls!=null||m.function_call!=null)return unknown("invalid_provider_response",{providerRef,httpStatus,reportedModel});
 const content=typeof m.content==="string"?m.content:Array.isArray(m.content)&&m.content.every(p=>p?.type==="text"&&typeof p.text==="string")?m.content.map(p=>p.text).join(""):null;
 const text=content?.trim()?content:typeof m.refusal==="string"&&m.refusal.trim()?m.refusal:null;
 if(!text||text.length>100000)return unknown("empty_or_oversized_reply",{providerRef,httpStatus,reportedModel});
 return {ok:true,modelId,text,usage:safeUsage(data.usage),providerRef,httpStatus,reportedModel};
}
export async function callMultiProvider({fetcher,apiKey,modelId,slug,family,messages,length,transport}){
 let response;
 try{response=await transport(apiKey,{model:slug,messages,...chatCompletionLimit(modelId,({short:512,medium:1024,long:2048})[length]??2048),stream:false},fetcher);}
 catch(e){return unknown(e?.name==="TimeoutError"||e?.name==="AbortError"?"provider_timeout_unknown":"provider_network_unknown");}
 // A JSON body is optional on errors; retain only fixed diagnostic categories, never raw body.
 let data=null;
 try{const raw=await response.text();if(raw.length>1500000)return unknown("oversized_provider_response",{httpStatus:response.status,providerRef:safeRef(response.headers?.get?.("x-request-id"))});data=JSON.parse(raw);}
 catch{if(response.ok)return unknown("invalid_provider_response",{httpStatus:response.status,providerRef:safeRef(response.headers?.get?.("x-request-id"))});}
 return classifyReply(response,data,{modelId,slug,family});
}
export async function advanceRound041({store,roundId,userId,expectedIndex,reply,authorize,memoryStore,memorySession=null,legacyClient=false,researchHistoryVersion=0,projectHistoryVersion=0,prepareRich,researchReady,runGrounded}){
 let round=await store.load(roundId,userId);
 if(!round)throw new MultiControlError("round_not_found",404);
 if(legacyClient)assertLegacyRound(round);
 if(roundRequiresResearchHistory(round)&&researchHistoryVersion!==1)throw new MultiControlError("client_upgrade_required",409);
 if(roundRequiresProjectHistory(round)&&projectHistoryVersion!==1)throw new MultiControlError("client_upgrade_required",409);
 const research=round.plan?.researchMode!==undefined;
 if(round.status!=="ready"||Number.isInteger(expectedIndex)&&round.currentIndex!==expectedIndex)return round;
 let researchInfo=null;
 if(research){
  if(typeof researchReady!=="function"||typeof runGrounded!=="function")throw new MultiControlError("research_answer_unavailable",409);
  researchInfo=await researchReady({round,userId});
  if(researchInfo?.researchStatus!=="ready"||typeof researchInfo.researchId!=="string")return {...round,...researchInfo};
 }
 const i=round.currentIndex,p=round.plan.participants[i];
 if(!p)throw new MultiControlError("invalid_round");
 const claimed=await store.claim(roundId,userId,i);
 if(!claimed)return await store.load(roundId,userId);
 const attempt=claimed.attemptId;
 const fail=async(ambiguous,details)=>await store.fail(roundId,userId,attempt,ambiguous,details)??await store.load(roundId,userId);
 let messages,providerMessages;
 try{
  let memories=[];
  if(memoryStore){
   const scope={userId,chatId:round.chatId,branchId:round.branchId,participantId:p.modelId};
   const independent=round.plan.discussionMode==="independent";
   const query=independent?round.plan.prompt:[round.plan.prompt,...round.replies.map(r=>r.text)].join("\n");
   const records=await memoryStore.loadAuthorized({...scope,query,...(memorySession?{roundId:round.id,attemptId:attempt,session:memorySession.session,aal:memorySession.aal}:{})});
   const priorIds=new Set((round.previous??[]).map(x=>x.id).filter(Boolean));
   const eligible=records.filter(r=>{
    if(r.visibility==="private")return r.participantId===p.modelId;
    if(round.plan.sharePreviousRounds===false)return false;
    return !independent||Array.isArray(r.sourceMessageIds)&&r.sourceMessageIds.length>0&&r.sourceMessageIds.every(id=>priorIds.has(id));
   });
   memories=selectMemory({...scope,query,records:eligible,maxChars:12000});
  }
  const attachmentContext={};
  messages=participantMessages(round.plan,i,round.replies,round.previous??[],memories,true,attachmentContext);
  if(round.plan.attachments!==undefined||attachmentContext.historyAttachments?.length){
   if(typeof prepareRich!=="function")throw Error("attachment_route_unavailable");
   providerMessages=await prepareRich({round,participant:p,messages,attemptId:attempt,historyAttachments:attachmentContext.historyAttachments??[]});
   if(!Array.isArray(providerMessages)||providerMessages.length<=messages.length)throw Error("attachment_context_missing");
  }
 }catch(e){return await fail(false,{reason:e?.message==="context_limit"?"context_error":"context_preparation_failed"});}
 try{if(!await authorize({round,participant:p,messages}))return await fail(false,{reason:"authorization_denied"});}
 catch{return await fail(false,{reason:"authorization_unavailable"});}
 // The transport can be called only after this durable transition; stop may race this,
 // so a failed transition must never dispatch.
 const dispatched=await store.sent(roundId,userId,attempt);
 if(!dispatched)return await store.load(roundId,userId);
 let response;
 const recover=async()=>{if(!research)return null;try{const current=await store.load(roundId,userId);if(current&&(current.currentIndex>i||current.status==="completed"))return current;}catch{}return null;};
 try{response=research?await runGrounded({round,participant:p,researchInfo,messages:providerMessages??messages,attemptId:attempt}):await reply({modelId:p.modelId,messages,length:p.length,attemptId:attempt,...(providerMessages?{providerMessages}:{})});}
 catch{const recovered=await recover();return recovered??await fail(true,{reason:"provider_outcome_unknown"});}
 if(!response?.ok){const recovered=await recover();return recovered??await fail(response?.unknown!==false,{reason:response?.reason??"provider_outcome_unknown",httpStatus:response?.httpStatus,providerRef:response?.providerRef,reportedModel:response?.reportedModel});}
 if(response.modelId!==p.modelId||typeof response.text!=="string"||!response.text.trim())return await fail(true,{reason:"invalid_provider_response"});
 // Persistence error must not trigger another provider call. Stale sent claim will
 // transition to outcome unknown for manual investigation.
 const {ok,...stored}=response;
 stored.contextTruncated=messages.some(m=>m.content.includes('"truncated":true'));
 const received=await store.receive(roundId,userId,attempt,stored);
 if(!received)return await store.load(roundId,userId);
 return await store.finish(roundId,userId,attempt)??await store.load(roundId,userId);
}
