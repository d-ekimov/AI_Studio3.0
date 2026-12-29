// Apply only after the native attachment binding patch. Cleanup remains available if the rich upload flag is disabled.
export function patchNativeMultiCleanupGateway(source){
 const imp='import { prepareNativeMultiAttachments } from "./native-multi-attachments.mjs";';
 if(source.split(imp).length!==2||source.includes('if(body.action==="multi-cleanup-run")')||!source.includes('if(body.action==="multi-create-with-attachments")'))throw Error("native_cleanup_gateway_source_mismatch");
 let r=source.replace(imp,()=>imp+'\nimport { createDeleteStore as createNativeDeleteStore,createDeleteStorageTransport as createNativeDeleteStorageTransport,runDeleteTicket as runNativeDeleteTicket } from "./shared-delete-worker.mjs";');
 const anchor='        if(body.action==="multi-create-with-attachments"){';
 const route=`        if(body.action==="multi-cleanup-run"){
          if(body.clientControlsVersion!==1||Object.keys(body).some(k=>!["action","clientControlsVersion","ticket"].includes(k))||!uuid(body.ticket)||typeof multiRuntime.authorizeCleanup!=="function")throw new GatewayError(400,"Некорректный запрос удаления вложений.");
          const session=verifiedSessionContext(authorization,user.id);
          if(!await multiRuntime.authorizeCleanup({userId:user.id,session:session.session,aal:session.aal,ticket:body.ticket}))throw new GatewayError(403,"Удаление не подтверждено.");
          const key=env("SUPABASE_SERVICE_ROLE_KEY"),store=createNativeDeleteStore({supabaseUrl,serviceKey:key,fetcher,kind:"multi"}),storage=createNativeDeleteStorageTransport({supabaseUrl,serviceKey:key,fetcher});
          return json(200,await runNativeDeleteTicket({owner:user.id,ticket:body.ticket,store,storage,kind:"multi"}));
        }
`;
 return r.replace(anchor,()=>route+anchor);
}
