// Apply after existing canonical + native research gateway patches.
export function patchNativeResearchStepGateway(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_research_step_gateway_source_mismatch");return s.replace(o,()=>n);};
 if(!source.includes('job.native_multi_round_id!=null')||source.includes('body.action==="native-step"'))throw Error("native_research_step_gateway_source_mismatch");
 let r=once(source,'import { researchStore } from "../_shared/research-store.mjs";','import { researchStore } from "../_shared/research-store.mjs";\nimport { verifiedSessionContext } from "../genapi/shared-canonical-text-gate.mjs";');
 r=once(r,'const {user}=await authenticatedUser(request,env,fetcher);','const {user,authorization}=await authenticatedUser(request,env,fetcher);');
 const a='   const id=uuid(body.id),job=await store.job(id,user.id);';
 return once(r,a,`   if(body.action==="native-step"){
    if(body.researchHistoryVersion!==1||Object.keys(body).some(k=>!["action","researchHistoryVersion","roundId","id"].includes(k)))throw new AuthError(400,"Некорректный запрос совместного исследования.");
    const id=uuid(body.id),roundId=uuid(body.roundId),session=verifiedSessionContext(authorization,user.id);
    if(env("GENAPI_MULTI_RICH_RESEARCH")!=="true"||!env("TAVILY_API_KEY"))return json(200,{accepted:false});
    const claimed=await store.rpc("multi_041_research_step_v3",{p_owner:user.id,p_session:session.session,p_aal:session.aal,p_round:roundId,p_job:id});
    if(claimed?.id&&(claimed.id!==id||claimed.user_id!==user.id||claimed.native_multi_round_id!==roundId))throw new AuthError(403,"Исследование не подтверждено.");
    if(claimed?.id)background(researchStep(claimed,{env,fetcher,store}));
    return json(202,{accepted:!!claimed?.id});
   }
`+a+'\n   if(job.native_multi_round_id!=null)throw new AuthError(403,"Используйте текущий диалог совместного исследования.");');
}
