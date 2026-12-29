export function patchSharedUploadCleanup(source){
 const once=(text,old,next)=>{if(text.split(old).length!==2)throw Error("gateway_source_mismatch");return text.replace(old,()=>next);};
 const imp='import { postGenapiChat } from "../_shared/genapi-transport.mjs";';
 let result=once(source,imp,imp+'\nimport { runUploadCleanup, createUploadCleanupStore, createDeleteStorageTransport as createCleanupStorageTransport } from "./shared-upload-cleanup.mjs";');
 const gate='      if(!allowlisted&&!(mediaRegistered&&exactMediaAction&&registeredMedia))throw new AuthError(403,"Доступ к GenAPI ещё не включён для этого аккаунта.");';
 return once(result,gate,gate+"\n      if(body.action===\"shared-upload-cleanup\"){\n        if(Object.keys(body).some(k=>![\"action\",\"batch\"].includes(k))||!uuid(body.batch))throw new GatewayError(400,\"Некорректная квитанция отмены загрузки.\");\n        const serviceKey=env(\"SUPABASE_SERVICE_ROLE_KEY\");\n        const result=await runUploadCleanup({owner:user.id,batch:body.batch,store:createUploadCleanupStore({supabaseUrl,serviceKey,fetcher}),storage:createCleanupStorageTransport({supabaseUrl,serviceKey,fetcher})});\n        return json(200,result);\n      }");
}
