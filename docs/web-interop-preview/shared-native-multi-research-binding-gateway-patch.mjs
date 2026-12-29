// Exact gateway patch after the native rich capability/cleanup patches. No generic research reply path.
export function patchNativeMultiResearchBindingGateway(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_research_binding_gateway_source_mismatch");return s.replace(o,()=>n);};
 if(!source.includes('if(body.action==="multi-create-with-attachments")')||!source.includes('import { verifiedSessionContext }')||source.includes('if(body.action==="multi-create-research")'))throw Error("native_research_binding_gateway_source_mismatch");
 const a='        if(body.action==="multi-create-with-attachments"){';
 let r=once(source,a,`        if(body.action==="multi-create-research"){
          if(env("GENAPI_MULTI_RICH_RESEARCH")!=="true"||!env("TAVILY_API_KEY")||legacyClient||body.clientControlsVersion!==1||typeof multiRuntime.createRoundResearch!=="function")throw new GatewayError(403,"Совместное исследование пока недоступно.");
          const allowed=["action","clientControlsVersion","chatId","branchId","roundId","attachmentBatch","participants","prompt","historyMode","sharePreviousRounds","discussionMode","query","mode","confirmed"];
          if(Object.keys(body).some(k=>!allowed.includes(k))||![body.chatId,body.branchId,body.roundId].every(uuid)||body.attachmentBatch!=null&&!uuid(body.attachmentBatch)||body.confirmed!==true||!["web","deep"].includes(body.mode)||typeof body.query!=="string")throw new GatewayError(400,"Некорректный запрос исследования.");
          let plan;try{plan=planRound(body,env,user.id);}catch{throw new GatewayError(400,"Некорректные настройки обсуждения.");}
          const query=body.query.trim();
          if(!query||query.length>500||query!==plan.prompt||plan.participants.some(p=>!["gpt-6-sol","deepseek-v4-1-flash","gemini-3-7-flash"].includes(p.modelId)))throw new GatewayError(400,"Неподдерживаемая модель или поисковый запрос.");
          const session=verifiedSessionContext(authorization,user.id);
          return json(200,publicRound(await multiRuntime.createRoundResearch({userId:user.id,session:session.session,aal:session.aal,chatId:body.chatId,branchId:body.branchId,roundId:body.roundId,batch:body.attachmentBatch??null,plan,query,mode:body.mode,confirmed:true})));
        }
`+a);
 const status='return json(200,publicRoundForClient(round,legacyClient));';
 if(r.split(status).length!==2)throw Error("native_research_status_source_mismatch");
 r=once(r,status,`if(round.plan.researchMode){if(legacyClient)throw new MultiControlError("client_upgrade_required",409);const session=verifiedSessionContext(authorization,user.id),research=await multiRuntime.researchStatus({userId:user.id,session:session.session,aal:session.aal,roundId:body.roundId});return json(200,publicRound({...round,...research}));}
          `+status);
 return r;
}
export function patchNativeResearchGenericAnswerDeny(source){
 const a="if not found or j.status<>'ready' or p_model not in ('chatgpt','deepseek','gemini') then raise exception 'Materials not ready';end if;";
 if(source.split(a).length!==2)throw Error("native_research_answer_source_mismatch");
 return source.replace(a,()=>a+"\n if j.native_multi_round_id is not null then raise exception 'Native research answer requires exact attempt';end if;");
}
export function patchNativeResearchLegacyGateway(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_research_legacy_gateway_source_mismatch");return s.replace(o,()=>n);};
 let r=once(source,'if(body.action==="create"){','if(body.action==="create"){\n    if(!["chat","multi"].includes(body.kind))throw new Error("Недопустимый вид исследования.");');
 return once(r,'if(body.action==="cancel"){','if(body.action==="cancel"){\n    if(job.native_multi_round_id!=null)throw new Error("Отменяйте совместное исследование через текущий диалог.");');
}
