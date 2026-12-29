-- Isolated candidate: explicitly select active project files for a separate immutable conversation copy.
-- No automatic context, no provider call, no raw client file bytes. Default rollback; service worker not yet wired.
BEGIN;
CREATE FUNCTION public.ai_shared_project_file_manifest_v1(p_expected uuid,p_project uuid,p_revision bigint,p_ids uuid[],p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;rev bigint;data jsonb;n bigint;total bigint;BEGIN
 u:=ravdic_shared_route_private.project_file_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_project IS NULL OR p_revision IS NULL OR p_revision<0 OR p_ids IS NULL OR cardinality(p_ids) NOT BETWEEN 1 AND 4 OR cardinality(p_ids)<>(SELECT count(DISTINCT i) FROM unnest(p_ids) i) THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 SELECT revision INTO STRICT rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=u;
 IF NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE user_id=u AND id=p_project) THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF rev<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',rev);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.project_files WHERE user_id=u AND project_id=p_project AND id=ANY(p_ids) AND state='active' AND ext='gif') THEN RETURN jsonb_build_object('state','unsupported_format');END IF;
 SELECT count(*),coalesce(sum(f.bytes),0),coalesce(jsonb_agg(jsonb_build_object('sourceId',f.id,'name',f.name,'mime',f.mime,'size',f.bytes,'ext',f.ext,'sha256',encode(f.sha256,'hex')) ORDER BY j.ord),'[]'::jsonb) INTO n,total,data
 FROM unnest(p_ids) WITH ORDINALITY AS j(id,ord)
 JOIN ravdic_shared_route_private.project_files f ON f.id=j.id AND f.user_id=u AND f.project_id=p_project AND f.state='active'
 JOIN storage.objects o ON o.id=f.storage_id AND o.bucket_id='chat-attachments' AND o.name=f.object_key AND o.version=f.storage_version AND o.metadata->>'size'=f.bytes::text AND o.metadata->>'mimetype'=f.mime;
 IF n<>cardinality(p_ids) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF total>20971520 THEN RETURN jsonb_build_object('state','capacity');END IF;
 RETURN jsonb_build_object('state','ready','projectId',p_project,'revision',rev,'files',data);
END $f$;

CREATE FUNCTION public.ai_shared_project_file_copy_binding_v1(p_owner uuid,p_session uuid,p_aal text,p_project uuid,p_file uuid,p_revision bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r jsonb;rev bigint;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF p_project IS NULL OR p_file IS NULL OR p_revision IS NULL OR p_revision<0 THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 SELECT revision INTO rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=p_owner;
 IF NOT FOUND OR rev<>p_revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 r:=public.ai_shared_project_file_read_binding_v1(p_owner,p_session,p_aal,p_project,p_file);
 IF r->>'state'<>'active' THEN RETURN r;END IF;
 IF r->>'mime'='image/gif' THEN RETURN jsonb_build_object('state','unsupported_format');END IF;
 RETURN r||jsonb_build_object('projectId',p_project,'revision',rev);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_file_manifest_v1(uuid,uuid,bigint,uuid[],boolean),public.ai_shared_project_file_copy_binding_v1(uuid,uuid,text,uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
-- Do not grant execution before binding exact ordinary/native upload tickets, worker and tests.
ROLLBACK;
