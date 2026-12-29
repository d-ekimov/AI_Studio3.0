BEGIN;
CREATE FUNCTION public.multi_041_create_project_v5(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_project uuid,p_workspace_revision bigint,p_selection jsonb,p_plan jsonb,p_batch uuid,p_mode text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE cap jsonb;dig bytea;ctx jsonb;fp bytea;r public.multi_rounds%ROWTYPE;b ravdic_shared_route_private.native_project_bindings%ROWTYPE;m uuid;actual_plan jsonb;result jsonb;created uuid;j public.research_jobs%ROWTYPE;
BEGIN
 cap:=public.multi_041_project_capabilities_v4(p_owner,p_session,p_aal);
 IF NOT ravdic_shared_route_private.canonical_project_selection_enabled() THEN RAISE EXCEPTION 'Selected project context unavailable' USING ERRCODE='42501';END IF;
 IF NOT ravdic_shared_route_private.canonical_project_selection_valid(p_selection) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF cap->>'nativeProject'<>'true' THEN RAISE EXCEPTION 'native project unavailable' USING ERRCODE='42501';END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_project IS NULL OR p_workspace_revision IS NULL OR p_workspace_revision<0 OR jsonb_typeof(p_plan) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_plan) k WHERE k NOT IN('prompt','participants','historyMode','sharePreviousRounds','discussionMode')) OR jsonb_typeof(p_plan->'participants') IS DISTINCT FROM 'array' OR jsonb_typeof(p_plan->'prompt') IS DISTINCT FROM 'string' OR p_plan->>'prompt' IS DISTINCT FROM btrim(p_plan->>'prompt') OR length(p_plan->>'prompt') NOT BETWEEN 1 AND 12000 OR coalesce(p_plan->>'historyMode','') NOT IN('economy','standard','extended') OR jsonb_typeof(p_plan->'sharePreviousRounds') IS DISTINCT FROM 'boolean' OR p_plan?'discussionMode' AND coalesce(p_plan->>'discussionMode','') NOT IN('sequential','independent') THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF jsonb_array_length(p_plan->'participants') NOT BETWEEN 2 AND 15 OR (SELECT count(DISTINCT value->>'modelId') FROM jsonb_array_elements(p_plan->'participants'))<>jsonb_array_length(p_plan->'participants') OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_plan->'participants') v WHERE jsonb_typeof(v) IS DISTINCT FROM 'object' OR length(coalesce(v->>'modelId','')) NOT BETWEEN 1 AND 120) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF p_mode IS NOT NULL AND (p_mode NOT IN('web','deep') OR length(p_plan->>'prompt')>500) THEN RETURN jsonb_build_object('state','invalid');END IF;
 -- Workspace lock is always acquired before Multi owner/chat locks.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));
 PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 IF ravdic_shared_route_private.native_multi_cleanup_frozen(p_chat) THEN RETURN jsonb_build_object('state','deleting');END IF;
 dig:=sha256(convert_to(jsonb_build_object('chat',p_chat,'branch',p_branch,'round',p_round,'project',p_project,'workspaceRevision',p_workspace_revision,'selection',p_selection,'plan',p_plan,'batch',p_batch,'mode',p_mode)::text,'UTF8'));
 SELECT * INTO b FROM ravdic_shared_route_private.native_project_bindings WHERE round_id=p_round;
 IF FOUND THEN
  IF b.user_id IS DISTINCT FROM p_owner OR b.request_digest IS DISTINCT FROM dig THEN RETURN jsonb_build_object('state','request_conflict');END IF;
  SELECT * INTO r FROM public.multi_rounds WHERE id=p_round AND user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
  IF NOT FOUND OR sha256(convert_to((r.plan->'projectContext')::text,'UTF8')) IS DISTINCT FROM b.context_digest OR NOT EXISTS(SELECT 1 FROM public.multi_memory_messages x WHERE x.id=b.message_id AND x.user_id=p_owner AND x.chat_id=p_chat AND x.branch_id=p_branch AND x.round_id=p_round AND x.role='user' AND x.content=p_plan->>'prompt') THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
  result:=jsonb_build_object('state','replayed','roundId',p_round,'projectId',b.project_id,'workspaceRevision',b.workspace_revision);
  IF p_mode IS NOT NULL THEN
   SELECT jx.* INTO j FROM public.research_jobs jx JOIN ravdic_shared_route_private.native_multi_research_bindings rb ON rb.job_id=jx.id AND rb.round_id=p_round AND rb.user_id=p_owner WHERE jx.user_id=p_owner AND jx.native_multi_round_id=p_round AND jx.mode=p_mode AND jx.query=p_plan->>'prompt';
   IF NOT FOUND THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
   result:=result||jsonb_build_object('researchId',j.id,'researchStatus',j.status);
  END IF;
  RETURN result;
 END IF;
 IF EXISTS(SELECT 1 FROM public.multi_rounds WHERE id=p_round) THEN RETURN jsonb_build_object('state','request_conflict');END IF;
 ctx:=ravdic_shared_route_private.canonical_project_snapshot_selected(p_owner,p_project,p_workspace_revision,p_selection);
 IF ctx->>'state'<>'ready' THEN RETURN ctx;END IF;
 ctx:=ctx->'snapshot';fp:=sha256(convert_to(ctx::text,'UTF8'));
 actual_plan:=p_plan||jsonb_build_object('projectContext',ctx);
 INSERT INTO ravdic_shared_route_private.native_project_intents VALUES(p_round,p_owner,p_chat,p_branch,fp);
 IF p_mode IS NOT NULL THEN
  result:=public.multi_041_create_research_v2(p_owner,p_session,p_aal,p_chat,p_branch,p_round,p_batch,actual_plan,p_plan->>'prompt',p_mode,true);
  IF result->>'roundId' IS DISTINCT FROM p_round::text THEN RAISE EXCEPTION 'round_conflict';END IF;
 ELSE
  IF p_batch IS NULL THEN created:=public.multi_041_create(p_owner,p_chat,p_branch,p_round,actual_plan);
  ELSE created:=public.multi_041_create_with_attachments_v2(p_owner,p_session,p_aal,p_chat,p_branch,p_round,p_batch,actual_plan);END IF;
  IF created IS DISTINCT FROM p_round THEN RAISE EXCEPTION 'round_conflict';END IF;
  result:=jsonb_build_object('roundId',p_round);
 END IF;
 SELECT id INTO STRICT m FROM public.multi_memory_messages WHERE user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND round_id=p_round AND role='user' AND content=p_plan->>'prompt';
 INSERT INTO ravdic_shared_route_private.native_project_bindings VALUES(p_round,p_owner,p_chat,p_branch,m,p_project,p_workspace_revision,dig,fp);
 INSERT INTO ravdic_shared_route_private.native_project_links VALUES(p_owner,p_project,p_chat,p_branch) ON CONFLICT DO NOTHING;
 DELETE FROM ravdic_shared_route_private.native_project_intents WHERE round_id=p_round;
 RETURN result||jsonb_build_object('state','created','projectId',p_project,'workspaceRevision',p_workspace_revision);
END $f$;

REVOKE ALL ON FUNCTION public.multi_041_create_project_v5(uuid,uuid,text,uuid,uuid,uuid,uuid,bigint,jsonb,jsonb,uuid,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.multi_041_create_project_v5(uuid,uuid,text,uuid,uuid,uuid,uuid,bigint,jsonb,jsonb,uuid,text,boolean) TO service_role;
COMMIT;
