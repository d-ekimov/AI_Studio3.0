// Apply after shared-native-multi-attachment-gateway-patch.mjs (verified session helper already imported).
export function patchNativeMultiAttachmentBindingGateway(source){
 const anchor='        if(body.action==="multi-create"){';
 if(source.includes('if(body.action==="multi-create-with-attachments")')||source.split(anchor).length!==2||!source.includes('prepareRich:async params=>')||!source.includes('import { verifiedSessionContext }'))throw Error("native_attachment_binding_gateway_source_mismatch");
 const route=`        if(body.action==="multi-create-with-attachments"){
          if(env("GENAPI_MULTI_RICH_ATTACHMENTS")!=="true"||legacyClient||body.clientControlsVersion!==1||typeof multiRuntime.createRoundWithAttachments!=="function")throw new GatewayError(403,"Вложения Мульти-ИИ пока недоступны.");
          const allowed=["action","clientControlsVersion","chatId","branchId","roundId","attachmentBatch","participants","prompt","historyMode","sharePreviousRounds","discussionMode"];
          if(Object.keys(body).some(k=>!allowed.includes(k))||![body.chatId,body.branchId,body.roundId,body.attachmentBatch].every(uuid))throw new GatewayError(400,"Некорректный запрос вложений Мульти-ИИ.");
          let plan;try{plan=planRound(body,env,user.id);}catch{throw new GatewayError(400,"Некорректные настройки обсуждения.");}
          if(plan.participants.some(p=>!["gpt-6-sol","deepseek-v4-1-flash","gemini-3-7-flash"].includes(p.modelId)))throw new GatewayError(400,"Выбранная модель не поддерживает вложения.");
          const session=verifiedSessionContext(authorization,user.id);
          return json(200,publicRound(await multiRuntime.createRoundWithAttachments({userId:user.id,session:session.session,aal:session.aal,chatId:body.chatId,branchId:body.branchId,roundId:body.roundId,batch:body.attachmentBatch,plan})));
        }
`;
 return source.replace(anchor,()=>route+anchor);
}
