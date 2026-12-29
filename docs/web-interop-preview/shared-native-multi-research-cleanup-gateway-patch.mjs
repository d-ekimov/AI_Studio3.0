// Requires native grounded receipt + cancellation SQL; no provider dispatch.
export function patchNativeMultiResearchCleanupGateway(source){
 const a='        if(["multi-stop","multi-resume","multi-skip","multi-retry","multi-reconcile"].includes(body.action)){';
 if(source.split(a).length!==2||!source.includes('runGrounded:async params=>')||source.includes('body.action==="multi-research-cancel"'))throw Error("native_research_cleanup_gateway_source_mismatch");
 return source.replace(a,()=>`        if(body.action==="multi-research-cancel"){
          if(legacyClient||body.clientControlsVersion!==1||body.confirmed!==true||Object.keys(body).some(k=>!["action","clientControlsVersion","roundId","confirmed"].includes(k))||typeof multiRuntime.cancelResearch!=="function")throw new GatewayError(400,"Требуется подтверждение отмены исследования.");
          const session=verifiedSessionContext(authorization,user.id);
          return json(200,publicRound(await multiRuntime.cancelResearch({userId:user.id,session:session.session,aal:session.aal,roundId:body.roundId,confirmed:true})));
        }
`+a);
}
