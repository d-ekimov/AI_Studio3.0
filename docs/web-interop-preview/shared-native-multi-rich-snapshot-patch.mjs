// Apply after the established bridge patch to actual public 041 create source.
export function patchNativeMultiRichSnapshot(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_rich_snapshot_source_mismatch");return s.replace(o,()=>n);};
 let s=once(source,"from public.multi_shared_rows_v2(p_user,p_chat,p_branch) order by sequence_no desc limit n","from public.multi_shared_rich_rows_v2(p_user,p_chat,p_branch) order by sequence_no desc limit n");
 s=once(s,"length(content)>12000 as truncated","length(content)>12000 as truncated,attachments");
 s=once(s,"sum(length(visible_text)+200)","sum(length(visible_text)+200+CASE WHEN attachments='[]'::jsonb THEN 0 ELSE length(attachments::text) END)");
 s=once(s,"'truncated',truncated) order by sequence_no)","'truncated',truncated)||CASE WHEN attachments='[]'::jsonb THEN '{}'::jsonb ELSE jsonb_build_object('attachments',attachments) END order by sequence_no)");
 return s;
}
