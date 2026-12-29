// Patch actual deployed definitions in memory or a private authorized checkout; no live source embedded.
const once=(text,old,next)=>{if(text.split(old).length!==2)throw Error("multi_source_mismatch");return text.replace(old,()=>next);};
export function patchMultiCreate(source){
 let result=once(source,"from public.multi_memory_messages where branch_id=p_branch and chat_id=p_chat and user_id=p_user order by sequence_no desc limit n","from public.multi_shared_rows_v2(p_user,p_chat,p_branch) order by sequence_no desc limit n");
 return once(result,"from public.multi_memory_messages where branch_id=p_branch and user_id=p_user;","from public.multi_shared_rows_v2(p_user,p_chat,p_branch);");
}
export function patchMultiDelete(source){
 return once(source,"delete from public.multi_memory_chats where id=any(p_chats) and user_id=p_user;","perform public.multi_shared_delete_legacy_v2(p_user,p_chats);\n delete from public.multi_memory_chats where id=any(p_chats) and user_id=p_user;");
}
