// Apply only after the exact canonical gateway patch. The public validateMessages
// function still rejects system roles from arbitrary client payloads.
export function patchCanonicalSystemPrompt(source){
 const once=(a,b)=>{if(source.split(a).length!==2)throw Error("system_gateway_anchor_mismatch");source=source.replace(a,()=>b);};
 const imp='import { canonicalTextTurn, createSharedTurnStore, SharedTurnError } from "./shared-canonical-text-gate.mjs";';
 once(imp,imp+'\nimport { splitVerifiedSystem } from "./canonical-system-prompt.mjs";');
 once('makePayload:async(messages,model)=>{let clean=validateMessages(messages);','makePayload:async(messages,model)=>{const {system,regular}=splitVerifiedSystem(messages);let clean=validateMessages(regular);');
 once('return {model:model.slug,messages:clean,...chatCompletionLimit(model.id,model.limit),stream:false};},','return {model:model.slug,messages:system?[system,...clean]:clean,...chatCompletionLimit(model.id,model.limit),stream:false};},');
 once('user,env,fetcher,messages:payload.messages,provider:value=>provider("chat",apiKey,value)}),','user,env,fetcher,userSystemInstructions:payload.messages[0]?.role==="system"?payload.messages[0].content:null,messages:payload.messages[0]?.role==="system"?payload.messages.slice(1):payload.messages,provider:value=>provider("chat",apiKey,value)}),');
 return source;
}
