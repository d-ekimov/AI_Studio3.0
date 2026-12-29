import {verifiedSessionContext,SharedTurnError} from "./shared-canonical-text-gate.mjs";
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function temporaryStore({supabaseUrl,serviceKey,fetcher=fetch}){
 const u=new URL(supabaseUrl);if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/"||!serviceKey)throw new SharedTurnError(503,"Сервер недоступен.");
 async function rpc(name,body){const r=await fetcher(u.origin+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:serviceKey,authorization:"Bearer "+serviceKey,"content-type":"application/json"},body:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(10000)});if(!r.ok)throw new SharedTurnError(503,"Квитанция не подтверждена.");return await r.json();}
 return {claim:(owner,session,aal,request,fingerprint)=>rpc("ai_shared_temporary_claim_v2",{p_owner:owner,p_session:session,p_aal:aal,p_request:request,p_fingerprint:fingerprint}),finish:(owner,request,claim,outcome)=>rpc("ai_shared_temporary_finish_v2",{p_owner:owner,p_request:request,p_claim:claim,p_outcome:outcome})};
}
export async function temporaryText({body,user,authorization,store,selectModel,makePayload,runProvider,beforeClaim=()=>{}}){
 if(!body||Object.keys(body).some(k=>!["action","requestId","model","messages","responseLength"].includes(k))||!["shared-temporary-chat","shared-compare-chat"].includes(body.action)||!uuid.test(body.requestId)||typeof body.model!=="string"||!["short","medium","long"].includes(body.responseLength)||!Array.isArray(body.messages)||body.messages.some(m=>!m||typeof m!=="object"||Object.keys(m).some(k=>!["role","content"].includes(k))))throw new SharedTurnError(400,"Некорректный временный запрос.");
 const owner=user.id,{session,aal}=verifiedSessionContext(authorization,owner),request=body.requestId,model=selectModel(body.model,body.responseLength);if(!model)return {state:"model_unavailable"};
 const payload=await makePayload(body.messages,model);
 const fingerprint=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(JSON.stringify({kind:body.action,payload})))),b=>b.toString(16).padStart(2,"0")).join("");
 beforeClaim();const claim=await store.claim(owner,session,aal,request,fingerprint);
 if(claim?.state!=="admitted"){if(["claimed","unknown","response_ready","request_conflict","denied"].includes(claim?.state))return {state:claim.state};throw new SharedTurnError(503,"Запуск не подтверждён.");}
 if(!uuid.test(claim.claim))throw new SharedTurnError(503,"Запуск не подтверждён.");
 const finish=async(outcome)=>{for(let n=0;n<2;n++){try{return await store.finish(owner,request,claim.claim,outcome);}catch{}}return null;};
 let answer;try{answer=await runProvider(payload,model);if(typeof answer!=="string"||!answer.trim()||answer.length>100000)throw Error();}catch{await finish("unknown");return {state:"unknown"};}
 const r=await finish("response_ready");return {state:r?.state==="recorded"?"response_ready":"receipt_unconfirmed",content:answer,modelId:model.id};
}
