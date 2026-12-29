// Apply only after native research binding, with the reviewed groundedChat callback extension.
export function patchNativeMultiGroundedGateway(source){
 const a='const result=await advanceRound041({store,memoryStore,roundId:body.roundId,userId:user.id,expectedIndex:body.expectedIndex,legacyClient,';
 if(source.split(a).length!==2||!source.includes('if(body.action==="multi-create-research")')||source.includes('runGrounded:async params=>'))throw Error("native_grounded_gateway_source_mismatch");
 return source.replace(a,()=>a+`
            researchReady:async params=>{if(env("GENAPI_MULTI_RICH_RESEARCH")!=="true")return {researchStatus:"disabled"};const session=verifiedSessionContext(authorization,user.id);return await multiRuntime.researchStatus({userId:user.id,session:session.session,aal:session.aal,roundId:params.round.id});},
            runGrounded:async params=>{
              const model=selected(params.participant.modelId),session=verifiedSessionContext(authorization,user.id);
              if(!model||!model.alias||model.id!==params.participant.modelId)throw new Error("research_model_unavailable");
              const cap=({short:512,medium:1024,long:2048})[params.participant.length]??2048;
              const answer=await groundedChat({body:{researchId:params.researchInfo.researchId,answerRequestId:params.round.id,model:model.alias},user,env,fetcher,messages:params.messages,provider:value=>provider("chat",apiKey,value),maxOutputTokens:cap,
                claimReceipt:async({job,model:alias,requestId})=>{
                  if(job.id!==params.researchInfo.researchId||job.user_id!==user.id||requestId!==params.round.id||alias!==model.alias)throw new Error("research_job_mismatch");
                  return await multiRuntime.claimResearchAnswer({userId:user.id,session:session.session,aal:session.aal,roundId:params.round.id,attemptId:params.attemptId,jobId:job.id,modelId:model.id});
                }});
              return {ok:true,modelId:model.id,text:answer.content,researchId:answer.research_job_id,citations:answer.citations};
            },`);
}
