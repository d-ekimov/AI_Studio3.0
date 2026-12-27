// Draft native Grok 3 adapter. Not imported by the production gateway.
// The provider must confirm a per-request token limit and response identity
// before a caller is permitted to pass a verified contract. No automatic retry.
const ENDPOINT="https://api.gen-api.ru/api/v1/networks/grok-3";
const MODEL="grok-3-beta";
const PRODUCT="grok-3";
const limitedFields=new Set(["max_tokens","max_completion_tokens"]);
const exactModel=v=>v===MODEL||v==="xai/"+MODEL||v==="x-ai/"+MODEL;
const safeId=v=>{
 const s=(typeof v==="number"&&Number.isSafeInteger(v)&&v>0)?String(v):v;
 return typeof s==="string"&&/^[1-9][0-9]{0,24}$/.test(s)?s:null;
};
const unknown=(reason,extra={})=>({ok:false,unknown:true,reason,...extra});
const rejected=(reason,extra={})=>({ok:false,unknown:false,reason,...extra});
const boundedFields=new Set([400,401,402,403,404,415,422,429]);
const capForLength=length=>({short:512,medium:1024,long:2048})[length];
export function nativeGrok3Payload({messages,length,contract}){
 const limit=capForLength(length);
 if(contract?.verified!==true||!limitedFields.has(contract.limitField)||!Number.isSafeInteger(limit))throw new Error("native_contract_unverified");
 if(!Array.isArray(messages)||!messages.length||messages.length>40||messages.some(m=>m?.role!=="user"||typeof m.content!=="string"||!m.content.trim()||m.content.length>12000)||messages.reduce((n,m)=>n+m.content.length,0)>60000)throw new Error("native_invalid_messages");
 return {model:MODEL,messages:messages.map(m=>({role:m.role,content:m.content})),is_sync:true,stream:false,n:1,[contract.limitField]:limit};
}
function usageOf(v){
 if(!v||typeof v!=="object")return null;
 const out={};for(const key of ["prompt_tokens","completion_tokens","total_tokens"]){if(Number.isSafeInteger(v[key])&&v[key]>=0)out[key]=v[key];}
 return Object.keys(out).length?out:null;
}
export function normalizeNativeGrok3(response,data){
 const httpStatus=response.status;
 const providerRef=safeId(data?.request_id)??safeId(data?.id);
 const metadata={httpStatus,providerRef};
 // A receipt or processing indication means the request may have incurred a charge.
 if(!response.ok){
  const accepted=providerRef!==null||["starting","processing","pending","success"].includes(data?.status);
  return boundedFields.has(httpStatus)&&!accepted?rejected("provider_rejected",metadata):unknown("provider_http_unknown",metadata);
 }
 if(!providerRef)return unknown("native_missing_request_id",metadata);
 if(data?.status!=="success")return unknown(data?.status==="error"?"native_provider_error":"native_result_pending",metadata);
 const full=Array.isArray(data.full_response)&&data.full_response.length===1?data.full_response[0]:null;
 const reported=full?.model??data.model;
 if(!exactModel(reported)||typeof data.model==="string"&&data.model!=="grok-3"&&!exactModel(data.model))return unknown("model_mismatch",metadata);
 let text=null,usage=null;
 if(full){
  if(!Array.isArray(full.choices)||full.choices.length!==1)return unknown("invalid_provider_response",metadata);
  const msg=full.choices[0]?.message;
  if(!msg||msg.tool_calls!=null||msg.function_call!=null)return unknown("invalid_provider_response",metadata);
  if(typeof msg.content==="string")text=msg.content;
  else if(typeof msg.refusal==="string")text=msg.refusal;
  usage=usageOf(full.usage);
 }else if(Array.isArray(data.result)&&data.result.length===1&&typeof data.result[0]==="string"){
  // This fallback still requires an exact reported model, not input echo.
  text=data.result[0];
 }
 if(typeof text!=="string"||!text.trim()||text.length>100000)return unknown("empty_or_oversized_reply",metadata);
 return {ok:true,modelId:PRODUCT,text,usage,reportedModel:reported,...metadata};
}
export async function callNativeGrok3({apiKey,fetcher,contract,messages,length}){
 let payload;
 try{payload=nativeGrok3Payload({messages,length,contract});}catch(e){return rejected(e.message);}
 if(typeof apiKey!=="string"||!apiKey||typeof fetcher!=="function")return rejected("native_not_configured");
 let response;
 try{response=await fetcher(ENDPOINT,{method:"POST",headers:{Authorization:"Bearer "+apiKey,Accept:"application/json","Content-Type":"application/json"},body:JSON.stringify(payload),signal:AbortSignal.timeout(90000),redirect:"error"});}
 catch(e){return unknown(e?.name==="TimeoutError"||e?.name==="AbortError"?"provider_timeout_unknown":"provider_network_unknown");}
 // Never persist raw body or prompts. No polling or second POST in this draft.
 let data=null;
 try{const raw=await response.text();if(raw.length>1500000)return unknown("oversized_provider_response",{httpStatus:response.status});data=JSON.parse(raw);}
 catch{if(response.ok)return unknown("invalid_provider_response",{httpStatus:response.status});}
 return normalizeNativeGrok3(response,data);
}
