// Apply after existing native rich snapshot patch.
export function patchNativeMultiResearchSnapshot(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_research_snapshot_source_mismatch");return s.replace(o,()=>n);};
 let s=once(source,"from public.multi_shared_rich_rows_v2(p_user,p_chat,p_branch) order by sequence_no desc limit n","from public.multi_shared_research_rows_v3(p_user,p_chat,p_branch) order by sequence_no desc limit n");
 s=once(s,"length(content)>12000 as truncated,attachments","length(content)>12000 as truncated,attachments,research_job_id,citations");
 s=once(s,"sum(length(visible_text)+200+CASE WHEN attachments='[]'::jsonb THEN 0 ELSE length(attachments::text) END)","sum(length(visible_text)+200+CASE WHEN attachments='[]'::jsonb THEN 0 ELSE length(attachments::text) END+CASE WHEN research_job_id IS NULL THEN 0 ELSE 80+length(citations::text) END)");
 s=once(s,"jsonb_build_object('attachments',attachments) END order by sequence_no)","jsonb_build_object('attachments',attachments) END||CASE WHEN research_job_id IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('research_job_id',research_job_id,'citations',citations) END order by sequence_no)");
 return s;
}
