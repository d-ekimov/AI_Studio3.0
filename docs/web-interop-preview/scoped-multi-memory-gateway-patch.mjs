// Source-anchor patch: session is per authenticated HTTP request, never shared
// inside the long-lived service runtime. Scoped mode refuses missing session.
export function patchScopedMultiMemory(source){
 const once=(a,b)=>{if(source.split(a).length!==2)throw Error("multi_memory_gateway_anchor_mismatch");source=source.replace(a,()=>b);};
 const imp='import { createOwnerRuntime041, advanceRound041, callMultiProvider, chatCompletionLimit, publicRound, publicRoundForClient, MultiControlError } from "./multi-041.mjs";';
 once(imp,imp+'\nimport { verifiedMultiMemorySession } from "./multi-memory-store.mjs";');
 once('advanceRound041({store,memoryStore,','advanceRound041({store,memoryStore,memorySession:env("GENAPI_MULTI_SCOPED_MEMORY_V3")==="true"?verifiedMultiMemorySession(authorization,user.id):null,');
 return source;
}
