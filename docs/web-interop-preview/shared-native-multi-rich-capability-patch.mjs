// Negotiate explicit newer client features. Old capability response stays byte-for-byte unchanged.
export function patchNativeMultiRichCapabilitiesGateway(source){
 const a='return json(200,{enabled,mode:enabled?"owner_direct":"disabled",historyModes:[100,200,500],maxParticipants:15,controlsVersion});';
 if(source.split(a).length!==2||!source.includes('if(body.action==="multi-restore-rich")'))throw Error("native_rich_capabilities_gateway_source_mismatch");
 return source.replace(a,()=>`let rich={};
        if(enabled&&controlsVersion===1&&body.richHistoryVersion===1&&typeof multiRuntime.richCapabilities==="function"){
          try{const session=verifiedSessionContext(authorization,user.id),r=await multiRuntime.richCapabilities({userId:user.id,session:session.session,aal:session.aal});rich={richHistoryVersion:r.richHistoryVersion,nativeCleanupVersion:r.nativeCleanupVersion,richAttachments:r.richAttachments&&env("GENAPI_MULTI_RICH_ATTACHMENTS")==="true"};}catch{}
        }
        return json(200,{enabled,mode:enabled?"owner_direct":"disabled",historyModes:[100,200,500],maxParticipants:15,controlsVersion,...rich});`);
}
