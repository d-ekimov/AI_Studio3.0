// Apply AFTER the already reviewed native research history gateway patch.
export function patchNativeProjectGateway(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_project_gateway_source_mismatch:"+o.slice(0,90));return s.replace(o,()=>n);};
 if(!source.includes('body.action==="multi-restore-research"')||!source.includes('researchHistoryVersion:body.researchHistoryVersion')||source.includes('body.action==="multi-create-project"'))throw Error("native_project_gateway_source_mismatch");
 let r=once(source,'return json(200,{enabled,mode:enabled?"owner_direct":"disabled",historyModes:[100,200,500],maxParticipants:15,controlsVersion,...rich,...research});',`let project={};
        if(enabled&&controlsVersion===1&&body.projectHistoryVersion===1&&typeof multiRuntime.projectCapabilities==="function"){
          try{const session=verifiedSessionContext(authorization,user.id),cap=await multiRuntime.projectCapabilities({userId:user.id,session:session.session,aal:session.aal});project={projectHistoryVersion:cap.projectHistoryVersion,nativeProject:cap.nativeProject&&env("GENAPI_MULTI_PROJECT_CONTEXT")==="true"};}catch{}
        }
        return json(200,{enabled,mode:enabled?"owner_direct":"disabled",historyModes:[100,200,500],maxParticipants:15,controlsVersion,...rich,...research,...project});`);
 const restore='        if(body.action==="multi-restore-research"){';
 r=once(r,restore,`        if(body.action==="multi-restore-project"){
          if(legacyClient||body.clientControlsVersion!==1||body.projectHistoryVersion!==1||body.researchHistoryVersion!==1||Object.keys(body).some(k=>!["action","clientControlsVersion","projectHistoryVersion","researchHistoryVersion","chatId","branchId","before"].includes(k))||!uuid(body.chatId)||!uuid(body.branchId)||(body.before!=null&&(!Number.isSafeInteger(body.before)||body.before<0))||typeof multiRuntime.restoreProjectMessages!=="function")throw new GatewayError(400,"Некорректный запрос истории проекта.");
          const session=verifiedSessionContext(authorization,user.id);
          return json(200,await multiRuntime.restoreProjectMessages({userId:user.id,session:session.session,aal:session.aal,chatId:body.chatId,branchId:body.branchId,before:body.before??null}));
        }
`+restore);
 const create='        if(body.action==="multi-create-research"){';
 r=once(r,create,`        if(body.action==="multi-create-project"){
          if(env("GENAPI_MULTI_PROJECT_CONTEXT")!=="true"||legacyClient||body.clientControlsVersion!==1||body.projectHistoryVersion!==1||body.researchHistoryVersion!==1||typeof multiRuntime.createRoundProject!=="function")throw new GatewayError(403,"Контекст проектов Мульти-ИИ пока недоступен.");
          const allowed=["action","clientControlsVersion","projectHistoryVersion","researchHistoryVersion","chatId","branchId","roundId","projectId","workspaceRevision","selection","attachmentBatch","participants","prompt","historyMode","sharePreviousRounds","discussionMode","mode","confirmed"];
          if(Object.keys(body).some(k=>!allowed.includes(k))||![body.chatId,body.branchId,body.roundId,body.projectId].every(uuid)||!Number.isSafeInteger(body.workspaceRevision)||body.workspaceRevision<0||body.confirmed!==true||body.attachmentBatch!=null&&!uuid(body.attachmentBatch)||body.mode!=null&&!["web","deep"].includes(body.mode))throw new GatewayError(400,"Некорректный контекст проекта.");
          if(body.attachmentBatch!=null&&env("GENAPI_MULTI_RICH_ATTACHMENTS")!=="true"||body.mode!=null&&(env("GENAPI_MULTI_RICH_RESEARCH")!=="true"||!env("TAVILY_API_KEY")))throw new GatewayError(403,"Выбранный режим недоступен.");
          let plan;try{plan=planRound(body,env,user.id);}catch{throw new GatewayError(400,"Некорректные настройки обсуждения.");}
          if(body.mode!=null&&plan.prompt.length>500||(body.mode!=null||body.attachmentBatch!=null)&&(plan.participants.length>3||plan.participants.some(p=>!["gpt-6-sol","deepseek-v4-1-flash","gemini-3-7-flash"].includes(p.modelId))))throw new GatewayError(400,"Неподдерживаемая модель или поисковый запрос.");
          const session=verifiedSessionContext(authorization,user.id);
          return json(200,publicRoundForClient(await multiRuntime.createRoundProject({userId:user.id,session:session.session,aal:session.aal,chatId:body.chatId,branchId:body.branchId,roundId:body.roundId,projectId:body.projectId,workspaceRevision:body.workspaceRevision,selection:body.selection??null,batch:body.attachmentBatch??null,mode:body.mode??null,plan,confirmed:true}),false,1,1));
        }
`+create);
 const check='if((legacyClient||body.projectHistoryVersion!==1)&&await multiRuntime.requiresProjectHistory({userId:user.id,chatId:body.chatId,branchId:body.branchId}))throw new MultiControlError("client_upgrade_required",409);';
 const research='return json(200,publicRound(await multiRuntime.createRoundResearch(';
 r=once(r,research,check+'\n          '+research);
 const prior='if((legacyClient||body.researchHistoryVersion!==1)&&await multiRuntime.requiresResearchHistory({userId:user.id,chatId:body.chatId,branchId:body.branchId}))throw new MultiControlError("client_upgrade_required",409);';
 if(r.split(prior).length!==3)throw Error("native_project_prior_gate_mismatch");
 r=r.replaceAll(prior,()=>check+'\n          '+prior);
 r=once(r,'"discussionMode","query","mode","confirmed","researchHistoryVersion"]','"discussionMode","query","mode","confirmed","researchHistoryVersion","projectHistoryVersion"]');
 r=once(r,'"discussionMode","researchHistoryVersion"];','"discussionMode","researchHistoryVersion","projectHistoryVersion"];');
 // Status/control/advance negotiate project history before any operation or provider call.
 const status='if(round.plan.researchMode){if(legacyClient||body.researchHistoryVersion!==1)throw';
 r=once(r,status,'publicRoundForClient(round,legacyClient,body.researchHistoryVersion,body.projectHistoryVersion);\n          '+status);
 r=once(r,'"researchHistoryVersion","roundId","confirmed"].includes(k)','"researchHistoryVersion","projectHistoryVersion","roundId","confirmed"].includes(k)');
 const cancel='return json(200,publicRound(await multiRuntime.cancelResearch(';
 r=once(r,cancel,'const current=await multiRuntime.store.load(body.roundId,user.id);if(!current)throw new MultiControlError("round_not_found",404);publicRoundForClient(current,legacyClient,body.researchHistoryVersion,body.projectHistoryVersion);\n          '+cancel);
 r=once(r,'expectedIndex:body.expectedIndex,legacyClient,researchHistoryVersion:body.researchHistoryVersion,','expectedIndex:body.expectedIndex,legacyClient,researchHistoryVersion:body.researchHistoryVersion,projectHistoryVersion:body.projectHistoryVersion,');
 const old='legacyClient,body.researchHistoryVersion)';
 if(r.split(old).length<4)throw Error("native_project_round_gate_mismatch");
 r=r.replaceAll(old,()=> 'legacyClient,body.researchHistoryVersion,body.projectHistoryVersion)');
 return r;
}
