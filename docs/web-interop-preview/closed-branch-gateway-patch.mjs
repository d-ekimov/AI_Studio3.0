// Source-anchor patch on the actual authenticated gateway. Disabled until a reviewed
// finance/receipt and model-specific context adapter has been installed.
export function patchClosedBranchGateway(source){
 const once=(a,b)=>{if(source.split(a).length!==2)throw Error("branch_gateway_anchor_mismatch");source=source.replace(a,()=>b);};
 const imp='import { textCatalog, resolveTextModel, validPilotResponse, CHAT_LENGTH_LIMITS } from "./text-catalog.mjs";';
 once(imp,imp+'\nimport { canonicalBranchTurn } from "./branch-gateway.mjs";');
 const anchor='      if (body.action === "catalog") return json(200, textCatalog(env, user.id));';
 once(anchor,anchor+'\n      if(body.action==="shared-branch-chat-turn"){const value=await canonicalBranchTurn({body,user,authorization,store:null,finance:null});return json(200,value);}');
 return source;
}
