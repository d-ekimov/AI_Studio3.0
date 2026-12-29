// Official Tavily include_usage and request_id are provider-reported evidence only.
// Legacy limiter keeps conservative reserved credits if evidence is missing.
// Nothing here calculates RUB or claims account billing is independently verified.
const requestRef=x=>typeof x==="string"&&/^[A-Za-z0-9._:-]{1,160}$/.test(x);
export function tavilyReportedUsage(data,endpoint,reserved){
 if(!["search","extract"].includes(endpoint)||![1,2].includes(reserved)||endpoint==="extract"&&reserved!==1)throw Error("invalid_research_reservation");
 const requestId=requestRef(data?.request_id)?data.request_id:null;
 const credits=Number.isSafeInteger(data?.usage?.credits)&&data.usage.credits>=0&&data.usage.credits<=2147483647?data.usage.credits:null;
 const evidenceState=requestId===null&&credits===null?"missing_both":requestId===null?"missing_request_id":credits===null?"missing_usage":credits>reserved?"over_limit":endpoint==="search"&&credits!==reserved?"usage_mismatch":"reported_unreconciled";
 return Object.freeze({requestId,credits,evidenceState,limiterCredits:evidenceState==="reported_unreconciled"?credits:reserved,mayContinue:!(credits!==null&&(credits>reserved||endpoint==="search"&&credits!==reserved)),accountTariffVerified:false});
}
export async function recordTavilyReportedUsage({enabled,store,job,callId,endpoint,reserved,data}){
 if(enabled!==true)return null;
 const v=tavilyReportedUsage(data,endpoint,reserved);
 const r=await store.rpc("ravdic_research_tavily_report_v1",{p_owner:job.user_id,p_job:job.id,p_call:callId,p_endpoint:endpoint,p_reserved:reserved,p_provider_request:v.requestId,p_reported:v.credits});
 if(!["saved","replayed"].includes(r?.state)||r.evidenceState!==v.evidenceState)throw Error("Не удалось подтвердить запись поискового расхода; автоматический повтор выключен.");
 if(!v.mayContinue)throw Error("Расход поискового API отличается от резерва. Новые вызовы остановлены до сверки.");
 return v;
}
