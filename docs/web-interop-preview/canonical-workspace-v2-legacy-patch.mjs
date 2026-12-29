// Exact public v1 source anchor; preserve templates and unsealed owners.
export function patchOldWorkspaceRead(source){
 const a=" IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;";
 if(source.split(a).length!==2||!source.includes('FUNCTION public.ai_mobile_workspace_read_v1(')||source.includes("shared_workspace_v2_required"))throw Error("workspace_v1_read_source_mismatch");
 return source.replace(a,()=>a+"\n IF p_kind IN ('projects','tasks') AND ravdic_shared_route_private.workspace_sealed(p_expected_user) THEN RETURN jsonb_build_object('status','shared_workspace_v2_required');END IF;");
}
export function patchOldWorkspaceWrite(source){
 const a=" IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;";
 if(source.split(a).length!==2||!source.includes('FUNCTION public.ai_mobile_workspace_write_v1(')||source.includes("shared_workspace_v2_required"))throw Error("workspace_v1_write_source_mismatch");
 return source.replace(a,()=>a+"\n IF p_kind IN ('projects','tasks') AND ravdic_shared_route_private.workspace_sealed(p_expected_user) THEN RETURN jsonb_build_object('status','shared_workspace_v2_required');END IF;");
}
