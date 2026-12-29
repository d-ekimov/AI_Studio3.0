// Applied after the existing verified research snapshot patch.
export function patchNativeProjectSnapshot(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_project_snapshot_source_mismatch:"+o);return s.replace(o,()=>n);};
 let s=once(source,"from public.multi_shared_research_rows_v3(p_user,p_chat,p_branch) order by sequence_no desc limit n","from public.multi_shared_project_rows_v4(p_user,p_chat,p_branch) order by sequence_no desc limit n");
 s=once(s,"length(content)>12000 as truncated,attachments,research_job_id,citations","length(content)>12000 as truncated,attachments,research_job_id,citations,project_context");
 s=once(s,"+CASE WHEN research_job_id IS NULL THEN 0 ELSE 80+length(citations::text) END)","+CASE WHEN research_job_id IS NULL THEN 0 ELSE 80+length(citations::text) END+CASE WHEN project_context IS NULL THEN 0 ELSE 80+length(project_context::text) END)");
 s=once(s,"jsonb_build_object('research_job_id',research_job_id,'citations',citations) END order by sequence_no)","jsonb_build_object('research_job_id',research_job_id,'citations',citations) END||CASE WHEN project_context IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('project_context',project_context) END order by sequence_no)");
 return s;
}
