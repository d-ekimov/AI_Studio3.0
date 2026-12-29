// Apply only to exact public v29-compatible native gateway source after canonical session helper is installed.
export function patchNativeMultiAttachmentGateway(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_attachment_gateway_source_mismatch");return s.replace(o,()=>n);};
 const imp='import { createOwnerRuntime041, advanceRound041, callMultiProvider, chatCompletionLimit, publicRound, publicRoundForClient, MultiControlError } from "./multi-041.mjs";';
 let s=once(source,imp,imp+'\nimport { prepareNativeMultiAttachments } from "./native-multi-attachments.mjs";\nimport { verifiedSessionContext } from "./shared-canonical-text-gate.mjs";');
 const start='const result=await advanceRound041({store,memoryStore,roundId:body.roundId,userId:user.id,expectedIndex:body.expectedIndex,legacyClient,';
 s=once(s,start,start+'\n            prepareRich:async params=>{const session=verifiedSessionContext(authorization,user.id);return await prepareNativeMultiAttachments({...params,userId:user.id,model:selected(params.participant.modelId),enabled:env("GENAPI_MULTI_RICH_ATTACHMENTS")==="true",prove:args=>multiRuntime.proveAttachment({...args,session:session.session,aal:session.aal}),supabaseUrl,supabaseKey,authorization,fetcher,tools:attachmentTools});},');
 s=once(s,'reply:async({modelId,messages,length})=>{','reply:async({modelId,messages,length,providerMessages})=>{');
 s=once(s,'return await callMultiProvider({fetcher,apiKey,modelId,slug,family,messages,length,transport:postGenapiChat});','return await callMultiProvider({fetcher,apiKey,modelId,slug,family,messages:providerMessages??messages,length,transport:postGenapiChat});');
 return s;
}
