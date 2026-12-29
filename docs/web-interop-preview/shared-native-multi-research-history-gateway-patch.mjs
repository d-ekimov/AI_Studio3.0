// Compose after native cleanup, with explicit version negotiation for research history.
export function patchNativeMultiResearchHistoryGateway(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_research_history_gateway_source_mismatch:"+o.slice(0,55));return s.replace(o,()=>n);};
 if(!source.includes('body.action==="multi-research-cancel"')||source.includes('body.action==="multi-restore-research"'))throw Error("native_research_history_gateway_source_mismatch");
 const a='return json(200,{enabled,mode:enabled?"owner_direct":"disabled",historyModes:[100,200,500],maxParticipants:15,controlsVersion,...rich});';
 let r=once(source,a,`let research={};
        if(enabled&&controlsVersion===1&&body.researchHistoryVersion===1&&typeof multiRuntime.researchCapabilities==="function"){
          try{const session=verifiedSessionContext(authorization,user.id),cap=await multiRuntime.researchCapabilities({userId:user.id,session:session.session,aal:session.aal});research={researchHistoryVersion:cap.researchHistoryVersion,nativeResearch:cap.nativeResearch&&env("GENAPI_MULTI_RICH_RESEARCH")==="true"&&!!env("TAVILY_API_KEY"),researchModels:cap.researchModels};}catch{}
        }
        return json(200,{enabled,mode:enabled?"owner_direct":"disabled",historyModes:[100,200,500],maxParticipants:15,controlsVersion,...rich,...research});`);
 const history='        if(body.action==="multi-restore-rich"){';
 r=once(r,history,`        if(body.action==="multi-restore-research"){
          if(legacyClient||body.clientControlsVersion!==1||body.researchHistoryVersion!==1||Object.keys(body).some(k=>!["action","clientControlsVersion","researchHistoryVersion","chatId","branchId","before"].includes(k))||!uuid(body.chatId)||!uuid(body.branchId)||(body.before!=null&&(!Number.isSafeInteger(body.before)||body.before<0))||typeof multiRuntime.restoreResearchMessages!=="function")throw new GatewayError(400,"Некорректный запрос истории исследования.");
          const session=verifiedSessionContext(authorization,user.id);
          return json(200,await multiRuntime.restoreResearchMessages({userId:user.id,session:session.session,aal:session.aal,chatId:body.chatId,branchId:body.branchId,before:body.before??null}));
        }
`+history);
 r=once(r,'if(env("GENAPI_MULTI_RICH_RESEARCH")!=="true"||!env("TAVILY_API_KEY")||legacyClient||body.clientControlsVersion!==1||','if(env("GENAPI_MULTI_RICH_RESEARCH")!=="true"||!env("TAVILY_API_KEY")||legacyClient||body.clientControlsVersion!==1||body.researchHistoryVersion!==1||');
 r=once(r,'"discussionMode","query","mode","confirmed"]','"discussionMode","query","mode","confirmed","researchHistoryVersion"]');
 r=once(r,'"discussionMode"];','"discussionMode","researchHistoryVersion"];');
 const pre='if((legacyClient||body.researchHistoryVersion!==1)&&await multiRuntime.requiresResearchHistory({userId:user.id,chatId:body.chatId,branchId:body.branchId}))throw new MultiControlError("client_upgrade_required",409);';
 const plain='return json(200,publicRoundForClient(await multiRuntime.createRound({userId:user.id,chatId:body.chatId,branchId:body.branchId,roundId:body.roundId,plan}),legacyClient));';
 r=once(r,plain,pre+'\n          '+plain.replace('legacyClient)','legacyClient,body.researchHistoryVersion)'));
 const attached='return json(200,publicRound(await multiRuntime.createRoundWithAttachments({userId:user.id,session:session.session,aal:session.aal,chatId:body.chatId,branchId:body.branchId,roundId:body.roundId,batch:body.attachmentBatch,plan})));';
 r=once(r,attached,pre+'\n          '+attached);
 r=once(r,'if(round.plan.researchMode){if(legacyClient)throw','if(round.plan.researchMode){if(legacyClient||body.researchHistoryVersion!==1)throw');
 r=once(r,'return json(200,publicRoundForClient(round,legacyClient));','return json(200,publicRoundForClient(round,legacyClient,body.researchHistoryVersion));');
 r=once(r,'if(legacyClient||body.clientControlsVersion!==1||body.confirmed!==true||Object.keys(body).some(k=>!["action","clientControlsVersion","roundId","confirmed"].includes(k))','if(legacyClient||body.clientControlsVersion!==1||body.researchHistoryVersion!==1||body.confirmed!==true||Object.keys(body).some(k=>!["action","clientControlsVersion","researchHistoryVersion","roundId","confirmed"].includes(k))');
 const control='return json(200,publicRound(await multiRuntime.control({userId:user.id,roundId:body.roundId,action:body.action.slice(6),expectedIndex:body.expectedIndex})));';
 r=once(r,control,`const current=await multiRuntime.store.load(body.roundId,user.id);
          if(!current)throw new MultiControlError("round_not_found",404);
          publicRoundForClient(current,legacyClient,body.researchHistoryVersion);
          const changed=await multiRuntime.control({userId:user.id,roundId:body.roundId,action:body.action.slice(6),expectedIndex:body.expectedIndex});
          if(changed.plan.researchMode){const session=verifiedSessionContext(authorization,user.id),research=await multiRuntime.researchStatus({userId:user.id,session:session.session,aal:session.aal,roundId:body.roundId});return json(200,publicRound({...changed,...research}));}
          return json(200,publicRoundForClient(changed,legacyClient,body.researchHistoryVersion));`);
 r=once(r,'expectedIndex:body.expectedIndex,legacyClient,','expectedIndex:body.expectedIndex,legacyClient,researchHistoryVersion:body.researchHistoryVersion,');
 r=once(r,'return json(200,publicRoundForClient(result,legacyClient));',`if(result.plan.researchMode){const session=verifiedSessionContext(authorization,user.id),research=await multiRuntime.researchStatus({userId:user.id,session:session.session,aal:session.aal,roundId:body.roundId});return json(200,publicRound({...result,...research}));}
          return json(200,publicRoundForClient(result,legacyClient,body.researchHistoryVersion));`);
 return r;
}
