-- Explicit selection of relevant project fields, tasks and memory records.
-- No automatic extraction, no arbitrary client text and no model/search dispatch.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN canonical_project_selection_ready boolean NOT NULL DEFAULT false;
CREATE FUNCTION ravdic_shared_route_private.canonical_project_selection_enabled() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce((SELECT canonical_project_selection_ready AND workspace_ready FROM ravdic_shared_route_private.control WHERE singleton),false)
$f$;
CREATE FUNCTION ravdic_shared_route_private.canonical_project_selection_valid(p jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $f$
DECLARE f jsonb;t jsonb;m jsonb;BEGIN
 IF jsonb_typeof(p) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(p))<>3 OR NOT(p?'fields' AND p?'taskIds' AND p?'memoryIds') OR octet_length(p::text)>10000 THEN RETURN false;END IF;
 f:=p->'fields';t:=p->'taskIds';m:=p->'memoryIds';
 IF jsonb_typeof(f) IS DISTINCT FROM 'array' OR jsonb_typeof(t) IS DISTINCT FROM 'array' OR jsonb_typeof(m) IS DISTINCT FROM 'array' THEN RETURN false;END IF;
 IF jsonb_array_length(f)>3 OR jsonb_array_length(t)>100 OR jsonb_array_length(m)>50 OR jsonb_array_length(f)+jsonb_array_length(t)+jsonb_array_length(m)=0 THEN RETURN false;END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(f) q WHERE jsonb_typeof(q) IS DISTINCT FROM 'string' OR q#>>'{}' NOT IN('description','notes','instructions'))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(t) q WHERE NOT ravdic_shared_route_private.workspace_uuid(q))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(m) q WHERE NOT ravdic_shared_route_private.workspace_uuid(q)) THEN RETURN false;END IF;
 RETURN (SELECT count(DISTINCT value) FROM jsonb_array_elements(f))=jsonb_array_length(f) AND (SELECT count(DISTINCT value) FROM jsonb_array_elements(t))=jsonb_array_length(t) AND (SELECT count(DISTINCT value) FROM jsonb_array_elements(m))=jsonb_array_length(m);
END $f$;
-- The caller holds workspace lock 318. Scope and exact revision are checked
-- before selecting data. Missing/foreign IDs reject atomically; nothing truncated.
CREATE FUNCTION ravdic_shared_route_private.canonical_project_snapshot_selected(p_owner uuid,p_project uuid,p_revision bigint,p_selection jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE rev bigint;proj public.ai_projects%ROWTYPE;p jsonb;t jsonb;m jsonb;ready boolean;BEGIN
 IF NOT ravdic_shared_route_private.canonical_project_selection_valid(p_selection) THEN RETURN jsonb_build_object('state','invalid');END IF;
 SELECT revision INTO STRICT rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=p_owner FOR SHARE;
 IF rev<>p_revision THEN RETURN jsonb_build_object('state','workspace_conflict','workspaceRevision',rev);END IF;
 SELECT * INTO proj FROM public.ai_projects WHERE id=p_project AND user_id=p_owner;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 p:=jsonb_build_object('id',proj.id,'name',proj.name,'archived',proj.archived,'state',proj.state);
 IF (p_selection->'fields')?'description' THEN p:=p||jsonb_build_object('description',proj.description);END IF;
 IF (p_selection->'fields')?'notes' THEN p:=p||jsonb_build_object('notes',proj.notes);END IF;
 IF (p_selection->'fields')?'instructions' THEN p:=p||jsonb_build_object('instructions',proj.instructions);END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'description',a.description,'tag',a.tag,'done',a.done,'priority',a.priority,'deadline',a.deadline) ORDER BY q.ord),'[]'::jsonb) INTO t
 FROM jsonb_array_elements_text(p_selection->'taskIds') WITH ORDINALITY q(id,ord) JOIN public.ai_tasks a ON a.id=q.id::uuid AND a.user_id=p_owner AND a.project_id=p_project;
 IF jsonb_array_length(t)<>jsonb_array_length(p_selection->'taskIds') THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 SELECT project_memory_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF jsonb_array_length(p_selection->'memoryIds')>0 AND NOT ready THEN RETURN jsonb_build_object('state','denied');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'content',a.content,'pinned',a.pinned) ORDER BY q.ord),'[]'::jsonb) INTO m
 FROM jsonb_array_elements_text(p_selection->'memoryIds') WITH ORDINALITY q(id,ord) JOIN ravdic_shared_route_private.project_memory a ON a.id=q.id::uuid AND a.user_id=p_owner AND a.project_id=p_project;
 IF jsonb_array_length(m)<>jsonb_array_length(p_selection->'memoryIds') THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 p:=jsonb_build_object('version',4,'workspaceRevision',rev,'project',p,'selection',p_selection,'tasks',t,'memories',m);
 IF octet_length(p::text)>10500 THEN RETURN jsonb_build_object('state','capacity');END IF;
 RETURN jsonb_build_object('state','ready','snapshot',p);
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.canonical_project_selection_enabled(),ravdic_shared_route_private.canonical_project_selection_valid(jsonb),ravdic_shared_route_private.canonical_project_snapshot_selected(uuid,uuid,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
CREATE FUNCTION public.ai_shared_project_selection_capability_v4(p_expected uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;memory boolean;BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 SELECT canonical_project_selection_ready,project_memory_ready INTO STRICT ready,memory FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 RETURN jsonb_build_object('version',4,'enabled',ready,'memoryEnabled',memory);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_selection_capability_v4(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_selection_capability_v4(uuid) TO authenticated;
COMMIT;
