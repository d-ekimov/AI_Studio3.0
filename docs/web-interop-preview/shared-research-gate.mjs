import {verifiedSessionContext,SharedTurnError} from "./shared-canonical-text-gate.mjs";
export {SharedTurnError};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const states=new Set(["queued","running","ready","failed","cancelled","unknown","research_pending","research_answer_pending","prepared","claimed","settled","reconcile","not_found","conflict","denied","consent_required","cancellation_pending"]);
export async function sharedResearchAction({body,user,authorization,env,store}){
 if(!body||typeof body!=="object"||Array.isArray(body)||!["shared-start","shared-ready","shared-cancel"].includes(body.action)||Object.keys(body).some(k=>!(body.action==="shared-cancel"?["action","chatId","requestId","confirmed"]:["action","chatId","requestId"]).includes(k))||!uuid.test(body.chatId)||!uuid.test(body.requestId))throw new SharedTurnError(400,"Некорректная задача общей истории.");
 const owner=user.id,{session,aal}=verifiedSessionContext(authorization,owner);
 if(body.action==="shared-start"&&!env("TAVILY_API_KEY"))throw new SharedTurnError(503,"Поисковый сервис недоступен.");
 if(body.action==="shared-cancel"&&body.confirmed!==true)return {state:"consent_required"};
 const result=await store.rpc(body.action==="shared-start"?"ai_shared_research_start_v2":body.action==="shared-ready"?"ai_shared_research_mark_ready_v2":"ai_shared_research_cancel_v2",{p_owner:owner,p_session:session,p_aal:aal,p_chat:body.chatId,p_request:body.requestId,...(body.action==="shared-cancel"?{p_confirmed:true}:{})});
 if(!result||!states.has(result.state)||result.researchId!=null&&!uuid.test(result.researchId)||result.revision!=null&&(!Number.isSafeInteger(result.revision)||result.revision<1))throw new SharedTurnError(503,"Состояние исследования не подтверждено.");
 return {state:result.state,...(result.researchId?{researchId:result.researchId}:{}),...(result.revision?{revision:result.revision}:{})};
}
