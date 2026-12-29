import {verifiedBranchPrompt} from "./branch-prompt.mjs";
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const digest=/^[0-9a-f]{64}$/;
const exact=(x,k)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===k.length&&k.every(a=>Object.hasOwn(x,a));
const safeInt=(n,min,max)=>Number.isSafeInteger(n)&&n>=min&&n<=max;
const stateOnly=state=>({state});
export function branchSession(authorization,owner){
 if(typeof authorization!=="string"||!authorization.startsWith("Bearer ")||!uuid.test(owner))throw Error("branch_auth");
 try{const b=authorization.slice(7).split(".");if(b.length!==3)throw Error();const raw=b[1].replace(/-/g,"+").replace(/_/g,"/");const p=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(raw),c=>c.charCodeAt(0))));if(p.sub!==owner||!uuid.test(p.session_id)||p.role!=="authenticated"||p.client_id!=null||!["aal1","aal2"].includes(p.aal))throw Error();return {session:p.session_id,aal:p.aal};}catch{throw Error("branch_auth");}
}
// Only the authenticated gateway may call this, after Auth /user verified the same bearer.
// All runtime providers/finance are injected explicitly. No production adapter is installed by this module.
export async function canonicalBranchTurn({body,user,authorization,store,finance,selectModel,preparePayload,runProvider}){
 if(!exact(body,["action","chatId","branchId","requestId"])||body.action!=="shared-branch-chat-turn"||![body.chatId,body.branchId,body.requestId].every(v=>uuid.test(v))||!uuid.test(user?.id))throw Error("branch_request_invalid");
 const {session,aal}=branchSession(authorization,user.id), scope={owner:user.id,session,aal,chatId:body.chatId,branchId:body.branchId,requestId:body.requestId};
 // If no vetted finance/adapters, stop before even reserving or claiming.
 if(!store||!finance||!["status","claim","settle"].every(k=>typeof store[k]==="function")||!["reserve","markExecution","releaseNotDispatched","protectUnknown","settleVerified"].every(k=>typeof finance[k]==="function")||![selectModel,preparePayload,runProvider].every(v=>typeof v==="function"))return stateOnly("disabled");
 const status=await store.status(scope);
 if(exact(status,["state"])&&["disabled","not_found","context_conflict"].includes(status.state))return status;
 const identity=x=>x?.branchId===scope.branchId&&x?.requestId===scope.requestId;
 if(!identity(status))throw Error("branch_status_mismatch");
 if(["claimed","unknown","reconcile","settled","cancelled"].includes(status.state)){if(!exact(status,["state","branchId","requestId","revision"])||!safeInt(status.revision,1,Number.MAX_SAFE_INTEGER))throw Error("branch_status_mismatch");return status;}
 if(!exact(status,["state","branchId","requestId","revision","model","responseLength","contextDigest","utf8Bytes","messageCount","attachmentCount","systemBytes"])||status.state!=="prepared"||!safeInt(status.revision,1,Number.MAX_SAFE_INTEGER)||typeof status.model!=="string"||!["short","medium","long"].includes(status.responseLength)||!digest.test(status.contextDigest)||!safeInt(status.utf8Bytes,1,60000)||!safeInt(status.messageCount,1,40)||!safeInt(status.attachmentCount,0,320)||!safeInt(status.systemBytes,0,6000)||status.systemBytes>status.utf8Bytes)throw Error("branch_quote_mismatch");
 const route=await selectModel(status.model,status.responseLength);if(!route||route.requestModel!==status.model||typeof route.slug!=="string"||!route.slug.trim()||!safeInt(route.maxOutputTokens,1,200000)||!safeInt(route.maxContextTokens,1,2000000))return stateOnly("model_unavailable");
 // Verified current provider tariff, input upper bound and funds must be reserved by finance.
 let reserved;try{reserved=await finance.reserve({...scope,quote:status,route});}catch{return stateOnly("reserve_unconfirmed");}
 if(reserved?.state==="insufficient_balance")return stateOnly("insufficient_balance");
 if(!exact(reserved,["state","verification","usageId","branchId","requestId","model","contextDigest","inputUpperBound","outputCap"])||reserved.state!=="reserved"||reserved.verification!=="verified_tariff_and_wallet_hold"||!identity(reserved)||!uuid.test(reserved.usageId)||reserved.model!==status.model||reserved.contextDigest!==status.contextDigest||!safeInt(reserved.inputUpperBound,1,route.maxContextTokens)||reserved.outputCap!==route.maxOutputTokens||reserved.inputUpperBound+reserved.outputCap>route.maxContextTokens)return stateOnly("reserve_unverified");
 const binding={...scope,usageId:reserved.usageId,contextDigest:status.contextDigest};
 let claim;try{claim=await store.claim(scope);}catch{try{await finance.protectUnknown(binding);}catch{}return stateOnly("receipt_unconfirmed");}
 if(claim?.state!=="admitted"){/* Another invocation may have claimed this same reserve. Never auto-release a hold after an ambiguous/non-admitted claim. */return stateOnly("receipt_unconfirmed");}
 if(!uuid.test(claim.claim)){try{await finance.protectUnknown(binding);}catch{}return stateOnly("receipt_unconfirmed");}
 const settle=async(outcome,answer=null)=>{for(let n=0;n<2;n++){try{return await store.settle({...scope,claimId:claim.claim,outcome,answer});}catch{}}return stateOnly("receipt_unconfirmed");};
 const unknown=async()=>{try{await finance.protectUnknown(binding);}catch{}try{await settle("unknown");}catch{}return stateOnly("receipt_unconfirmed");};
 let mapped,payload,measured;
 try{mapped=verifiedBranchPrompt(claim,{expectedBranchId:scope.branchId,expectedModel:status.model});if(mapped.utf8Bytes!==status.utf8Bytes||mapped.messages.length!==status.messageCount||mapped.messages.reduce((n,m)=>n+m.attachments.length,0)!==status.attachmentCount||mapped.responseLength!==status.responseLength||mapped.messages.filter(m=>m.role==='system').reduce((n,m)=>n+new TextEncoder().encode(m.content).length,0)!==status.systemBytes)throw Error();
  measured=await preparePayload({prompt:mapped,route,reserved});if(!measured||measured.verification!=="model_specific_upper_bound"||!safeInt(measured.inputUpperBound,1,reserved.inputUpperBound)||!measured.payload||measured.payload.model!==route.slug||measured.payload.stream!==false||!Array.isArray(measured.payload.messages)||measured.payload.messages.length!==mapped.messages.length||measured.payload.messages.some((m,i)=>m?.role!==mapped.messages[i].role||m.role==='system'&&m.content!==mapped.messages[i].content))throw Error();payload=measured.payload;
 }catch{try{const released=await finance.releaseNotDispatched({...binding,claimId:claim.claim,claimState:"admitted_not_sent"});if(released?.state!=="released")return await unknown();const result=await settle("not_dispatched");return result?.state==="cancelled"?stateOnly("cancelled"):stateOnly("receipt_unconfirmed");}catch{return await unknown();}}
 let admitted;try{admitted=await finance.markExecution({...binding,claimId:claim.claim,inputUpperBound:measured.inputUpperBound});}catch{return await unknown();}
 if(!exact(admitted,["state","usageId","requestId"])||admitted.state!=="execution_admitted"||admitted.usageId!==binding.usageId||admitted.requestId!==scope.requestId)return await unknown();
 let result;try{result=await runProvider(payload,route);}catch{return await unknown();}
 if(!result||typeof result.answer!=="string"||!result.answer.trim()||new TextEncoder().encode(result.answer).length>400000||!result.receipt)return await unknown();
 let paid;try{paid=await finance.settleVerified({...binding,claimId:claim.claim,receipt:result.receipt});}catch{return await unknown();}
 if(!exact(paid,["state","verification","usageId","receiptDigest"])||paid.state!=="settled"||paid.verification!=="independent_provider_receipt"||paid.usageId!==binding.usageId||!digest.test(paid.receiptDigest))return await unknown();
 // Exact database settlement is idempotent. Never redispatch even if acknowledgement is lost.
 const saved=await settle("answered",result.answer);return saved?.state==="settled"?saved:stateOnly("receipt_unconfirmed");
}
