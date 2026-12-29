export function patchSharedResearchGateway(source){
 const once=(text,old,next)=>{if(text.split(old).length!==2)throw Error("research_gateway_source_mismatch");return text.replace(old,()=>next);};
 const imp='import { researchHistoryAction } from "./history.mjs";';
 let result=once(source,imp,imp+'\nimport { sharedResearchAction, SharedTurnError } from "./shared-research-gate.mjs";');
 const anchor='   const store=storeFactory();\n   if(["history-list","history-restore","answer-status"].includes(body.action))return json(200,await researchHistoryAction(store,user.id,body));';
 const updated='   const store=storeFactory();\n   if(["shared-start","shared-ready","shared-cancel"].includes(body.action)){\n    try{return json(200,await sharedResearchAction({body,user,authorization:request.headers.get("authorization"),env,store}));}\n    catch(error){if(error instanceof SharedTurnError)throw new AuthError(error.status,error.message);throw error;}\n   }\n   if(["history-list","history-restore","answer-status"].includes(body.action))return json(200,await researchHistoryAction(store,user.id,body));';
 return once(result,anchor,updated);
}
