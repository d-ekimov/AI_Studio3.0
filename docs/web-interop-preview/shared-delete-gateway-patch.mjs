export function patchSharedDeleteRoute(source){
 const once=(text,old,next)=>{if(text.split(old).length!==2)throw Error("gateway_source_mismatch");return text.replace(old,()=>next);};
 const imp='import { postGenapiChat } from "../_shared/genapi-transport.mjs";';
 let result=once(source,imp,imp+'\nimport { runDeleteTicket, createDeleteStore, createDeleteStorageTransport } from "./shared-delete-worker.mjs";');
 const gate='      if(!allowlisted&&!(mediaRegistered&&exactMediaAction&&registeredMedia))throw new AuthError(403,"Доступ к GenAPI ещё не включён для этого аккаунта.");';
 return once(result,gate,gate+"\n      if(body.action===\"shared-delete-run\"){\n        if(Object.keys(body).some(k=>![\"action\",\"ticket\"].includes(k))||!uuid(body.ticket))throw new GatewayError(400,\"Некорректная квитанция удаления.\");\n        const serviceKey=env(\"SUPABASE_SERVICE_ROLE_KEY\");\n        const result=await runDeleteTicket({owner:user.id,ticket:body.ticket,store:createDeleteStore({supabaseUrl,serviceKey,fetcher}),storage:createDeleteStorageTransport({supabaseUrl,serviceKey,fetcher})});\n        return json(200,result);\n      }");
}
