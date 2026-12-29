-- Default-disabled canonical project attachment; no client-supplied snapshot.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN canonical_project_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_shared_route_private.canonical_project_turns(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 request_id uuid NOT NULL,
 chat_id uuid NOT NULL REFERENCES public.ai_chats(id) ON DELETE CASCADE,
 message_id uuid NOT NULL UNIQUE REFERENCES public.ai_messages(id) ON DELETE CASCADE,
 -- Project ID intentionally NOT a foreign key: history survives project deletion.
 project_id uuid NOT NULL,workspace_revision bigint NOT NULL CHECK(workspace_revision>=0),
 operation_digest bytea NOT NULL,content_digest bytea NOT NULL,
 PRIMARY KEY(user_id,request_id)
);
CREATE TABLE ravdic_shared_route_private.canonical_project_chats(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 project_id uuid NOT NULL REFERENCES public.ai_projects(id) ON DELETE CASCADE,
 chat_id uuid NOT NULL REFERENCES public.ai_chats(id) ON DELETE CASCADE,
 PRIMARY KEY(user_id,project_id,chat_id)
);
ALTER TABLE ravdic_shared_route_private.canonical_project_turns ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.canonical_project_chats ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.canonical_project_turns,ravdic_shared_route_private.canonical_project_chats FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.workspace_sealed(uuid) TO ravdic_shared_writer;
CREATE FUNCTION ravdic_shared_route_private.canonical_project_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 SELECT canonical_project_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RAISE EXCEPTION 'Canonical project context unavailable' USING ERRCODE='42501';END IF;
 RETURN u;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.canonical_project_owner(uuid) FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
CREATE FUNCTION public.ai_shared_project_context_capability_v3(p_expected uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 SELECT canonical_project_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 RETURN jsonb_build_object('version',3,'enabled',ready);
END $f$;
-- Caller must hold workspace lock 318. Snapshot is constructed from canonical rows,
-- only owned tasks, with stable IDs/order. No client text is treated as project data.
CREATE FUNCTION ravdic_shared_route_private.canonical_project_snapshot(p_owner uuid,p_project uuid,p_revision bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE rev bigint;p jsonb;t jsonb;BEGIN
 SELECT revision INTO STRICT rev FROM ravdic_shared_route_private.workspace_heads WHERE user_id=p_owner FOR SHARE;
 IF rev<>p_revision THEN RETURN jsonb_build_object('state','workspace_conflict','workspaceRevision',rev);END IF;
 SELECT jsonb_build_object('id',a.id,'name',a.name,'description',a.description,'notes',a.notes,'instructions',a.instructions,'archived',a.archived,'state',a.state) INTO p
 FROM public.ai_projects a WHERE a.id=p_project AND a.user_id=p_owner;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF EXISTS(SELECT 1 FROM public.ai_tasks WHERE project_id=p_project AND user_id<>p_owner) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF (SELECT count(*) FROM public.ai_tasks WHERE project_id=p_project AND user_id=p_owner)>100 THEN RETURN jsonb_build_object('state','capacity');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'description',a.description,'tag',a.tag,'done',a.done,'priority',a.priority,'deadline',a.deadline) ORDER BY a.workspace_order NULLS LAST,a.created_at DESC,a.id),'[]'::jsonb) INTO t
 FROM public.ai_tasks a WHERE a.project_id=p_project AND a.user_id=p_owner;
 p:=jsonb_build_object('version',3,'workspaceRevision',rev,'project',p,'tasks',t);
 IF octet_length(p::text)>10500 THEN RETURN jsonb_build_object('state','capacity');END IF;
 RETURN jsonb_build_object('state','ready','snapshot',p);
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.canonical_project_snapshot(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer;
-- Single operation for normal model context or explicitly confirmed research.
-- Research reuses the typed-prefix protocol; the search worker never receives project bytes.
CREATE FUNCTION public.ai_shared_project_turn_prepare_v3(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_project uuid,p_workspace_revision bigint,p_confirmed boolean,p_mode text DEFAULT NULL,p_batch uuid DEFAULT NULL,p_response_length text DEFAULT 'long') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;receipt ravdic_shared_route_private.canonical_project_turns%ROWTYPE;t ravdic_shared_route_private.turns%ROWTYPE;r jsonb;s jsonb;q text:=p_text;marker constant text:=E'\n\n[AI_STUDIO_PROJECT_V1]\n';body text;dig bytea;fp bytea;
BEGIN
 u:=ravdic_shared_route_private.canonical_project_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_mode IS NOT NULL THEN
  IF p_mode NOT IN('web','deep') OR p_model IS NULL OR p_model NOT IN('chatgpt','deepseek','gemini','gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash') THEN RETURN jsonb_build_object('state','invalid');END IF;
  PERFORM ravdic_shared_route_private.assert_project_research_owner(p_expected,p_batch IS NOT NULL);
  q:=btrim(q);
  IF length(q) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('state','invalid');END IF;
 END IF;
 IF p_batch IS NOT NULL THEN PERFORM ravdic_shared_route_private.assert_upload_owner(p_expected);END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_message IS NULL OR p_project IS NULL OR p_revision IS NULL OR p_revision<1 OR p_workspace_revision IS NULL OR p_workspace_revision<0 OR p_model IS NULL OR length(btrim(p_model)) NOT BETWEEN 1 AND 120 OR q IS NULL OR length(btrim(q))=0 OR octet_length(q)>12000 OR position(marker IN q)>0 OR p_response_length IS NULL OR p_response_length NOT IN('short','medium','long') OR (p_mode IS NOT NULL OR p_batch IS NOT NULL) AND p_response_length<>'long' THEN RETURN jsonb_build_object('state','invalid');END IF;
 dig:=sha256(convert_to(jsonb_build_object('chat',p_chat,'request',p_request,'message',p_message,'revision',p_revision,'model',p_model,'text',q,'project',p_project,'workspaceRevision',p_workspace_revision,'mode',p_mode,'batch',p_batch,'responseLength',p_response_length)::text,'UTF8'));
 -- Lock order never reverses: workspace first then ordinary chat.
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO receipt FROM ravdic_shared_route_private.canonical_project_turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN
  IF receipt.operation_digest IS DISTINCT FROM dig THEN RETURN jsonb_build_object('state','request_conflict');END IF;
  SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request AND chat_id=p_chat AND user_message_id=p_message AND prompt_digest=receipt.content_digest;
  IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_messages m JOIN public.ai_chats c ON c.id=m.chat_id WHERE m.id=p_message AND c.id=p_chat AND c.user_id=u AND m.role='user' AND sha256(convert_to(m.content,'UTF8'))=receipt.content_digest) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
  RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);
 END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request) THEN RETURN jsonb_build_object('state','request_conflict');END IF;
 s:=ravdic_shared_route_private.canonical_project_snapshot(u,p_project,p_workspace_revision);
 IF s->>'state'<>'ready' THEN RETURN s;END IF;
 body:=q||marker||(s->'snapshot')::text;
 IF octet_length(body)>12000 THEN RETURN jsonb_build_object('state','capacity');END IF;
 fp:=sha256(convert_to(body,'UTF8'));
 IF p_batch IS NULL THEN r:=public.ai_shared_turn_prepare_v2(u,p_chat,p_request,p_message,p_revision,p_model,body,p_response_length);
 ELSE r:=public.ai_shared_turn_prepare_files_v2(u,p_chat,p_request,p_message,p_revision,p_model,body,p_batch);END IF;
 IF r->>'state'<>'prepared' THEN RETURN r;END IF;
 INSERT INTO ravdic_shared_route_private.canonical_project_turns(user_id,request_id,chat_id,message_id,project_id,workspace_revision,operation_digest,content_digest)
 VALUES(u,p_request,p_chat,p_message,p_project,p_workspace_revision,dig,fp);
 INSERT INTO ravdic_shared_route_private.canonical_project_chats(user_id,project_id,chat_id) VALUES(u,p_project,p_chat) ON CONFLICT DO NOTHING;
 IF p_mode IS NOT NULL THEN
  INSERT INTO ravdic_shared_route_private.research_bindings(user_id,chat_id,turn_request,user_message_id,query_digest,mode,project_query_prefix)
   VALUES(u,p_chat,p_request,p_message,sha256(convert_to(q,'UTF8')),p_mode,true);
  UPDATE ravdic_shared_route_private.turns SET state='research_pending',research_mode=p_mode WHERE user_id=u AND request_id=p_request AND state='prepared';
  IF NOT FOUND THEN RAISE EXCEPTION 'Project research state changed' USING ERRCODE='40001';END IF;
  RETURN jsonb_build_object('state','research_pending','revision',(r->>'revision')::bigint,'request',p_request);
 END IF;
 RETURN r;
END $f$;
-- Only server-verified metadata can identify a canonical card. Plain marker text
-- has no receipt and is displayed as ordinary/unverified user content.
CREATE FUNCTION public.ai_shared_project_context_read_v3(p_expected uuid,p_chat uuid,p_messages uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;r jsonb;marker constant text:=E'\n\n[AI_STUDIO_PROJECT_V1]\n';BEGIN
 u:=ravdic_shared_route_private.canonical_project_owner(p_expected);
 IF p_chat IS NULL OR p_messages IS NULL OR cardinality(p_messages)>40 OR EXISTS(SELECT 1 FROM unnest(p_messages) v WHERE v IS NULL) OR cardinality(p_messages)<>(SELECT count(DISTINCT v) FROM unnest(p_messages) v) THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 IF NOT EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=p_chat AND c.user_id=u) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.heads h WHERE h.chat_id=p_chat AND h.user_id=u AND h.state='active') THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.canonical_project_turns t LEFT JOIN public.ai_messages m ON m.id=t.message_id AND m.chat_id=t.chat_id WHERE t.user_id=u AND t.chat_id=p_chat AND t.message_id=ANY(p_messages) AND (m.id IS NULL OR m.role<>'user' OR sha256(convert_to(m.content,'UTF8')) IS DISTINCT FROM t.content_digest OR position(marker IN m.content)<=1)) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('messageId',t.message_id,'projectId',t.project_id,'workspaceRevision',t.workspace_revision,'snapshot',split_part(m.content,marker,2)::jsonb,'text',split_part(m.content,marker,1)) ORDER BY m.created_at,m.id),'[]'::jsonb) INTO r FROM ravdic_shared_route_private.canonical_project_turns t JOIN public.ai_messages m ON m.id=t.message_id AND m.chat_id=t.chat_id WHERE t.user_id=u AND t.chat_id=p_chat AND t.message_id=ANY(p_messages);
 RETURN jsonb_build_object('state','ready','cards',r);
END $f$;
CREATE FUNCTION public.ai_shared_project_chats_v3(p_expected uuid,p_project uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;r jsonb;n bigint;BEGIN
 u:=ravdic_shared_route_private.canonical_project_owner(p_expected);
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 IF NOT EXISTS(SELECT 1 FROM public.ai_projects p WHERE p.id=p_project AND p.user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'title',title,'updatedAt',updated_at) ORDER BY updated_at DESC,id),'[]'::jsonb),count(*) INTO r,n FROM (
 SELECT c.id,c.title,c.updated_at FROM ravdic_shared_route_private.canonical_project_chats l JOIN public.ai_chats c ON c.id=l.chat_id AND c.user_id=l.user_id JOIN ravdic_shared_route_private.heads h ON h.chat_id=c.id AND h.user_id=c.user_id AND h.state='active' WHERE l.user_id=u AND l.project_id=p_project ORDER BY c.updated_at DESC,c.id LIMIT 101
 ) matched;
 IF n>100 THEN RETURN jsonb_build_object('state','capacity');END IF;
 RETURN jsonb_build_object('state','ready','chats',r);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_context_capability_v3(uuid),public.ai_shared_project_turn_prepare_v3(uuid,uuid,uuid,uuid,bigint,text,text,uuid,bigint,boolean,text,uuid,text),public.ai_shared_project_context_read_v3(uuid,uuid,uuid[]),public.ai_shared_project_chats_v3(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_project_context_capability_v3(uuid),public.ai_shared_project_turn_prepare_v3(uuid,uuid,uuid,uuid,bigint,text,text,uuid,bigint,boolean,text,uuid,text),public.ai_shared_project_context_read_v3(uuid,uuid,uuid[]),public.ai_shared_project_chats_v3(uuid,uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.ai_shared_project_research_prepare_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_query text,p_project_snapshot text,p_mode text,p_confirmed boolean,p_batch uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;r jsonb;q text:=btrim(p_query);marker constant text:=E'\n\n[AI_STUDIO_PROJECT_V1]\n';full_text text;fp bytea;
BEGIN
 u:=ravdic_shared_route_private.assert_project_research_owner(p_expected,p_batch IS NOT NULL);
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,318));
 IF ravdic_shared_route_private.workspace_sealed(u) THEN RETURN jsonb_build_object('state','canonical_project_required');END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_message IS NULL OR p_revision IS NULL OR p_revision<1 OR p_mode IS NULL OR p_mode NOT IN('web','deep') OR q IS NULL OR length(q) NOT BETWEEN 1 AND 500 OR position(marker IN q)>0 OR p_project_snapshot IS NULL OR length(btrim(p_project_snapshot))=0 OR octet_length(p_project_snapshot)>12000 OR p_model IS NULL OR p_model NOT IN('chatgpt','deepseek','gemini','gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash') THEN RETURN jsonb_build_object('state','invalid');END IF;
 full_text:=q||marker||p_project_snapshot;IF octet_length(full_text)>12000 THEN RETURN jsonb_build_object('state','invalid');END IF;
 fp:=sha256(convert_to(full_text,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN
  IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.prompt_digest=fp AND t.research_mode=p_mode AND t.upload_batch_id IS NOT DISTINCT FROM p_batch AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.research_bindings b WHERE b.user_id=u AND b.chat_id=p_chat AND b.turn_request=p_request AND b.project_query_prefix AND b.query_digest=sha256(convert_to(q,'UTF8'))) THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;
  RETURN jsonb_build_object('state','request_conflict');
 END IF;
 IF p_batch IS NULL THEN r:=public.ai_shared_turn_prepare_v2(u,p_chat,p_request,p_message,p_revision,p_model,full_text,'long');
 ELSE r:=public.ai_shared_turn_prepare_files_v2(u,p_chat,p_request,p_message,p_revision,p_model,full_text,p_batch);END IF;
 IF r->>'state'<>'prepared' THEN RETURN r;END IF;
 INSERT INTO ravdic_shared_route_private.research_bindings(user_id,chat_id,turn_request,user_message_id,query_digest,mode,project_query_prefix) VALUES(u,p_chat,p_request,p_message,sha256(convert_to(q,'UTF8')),p_mode,true);
 UPDATE ravdic_shared_route_private.turns SET state='research_pending',research_mode=p_mode WHERE user_id=u AND request_id=p_request AND upload_batch_id IS NOT DISTINCT FROM p_batch AND state='prepared';
 IF NOT FOUND THEN RAISE EXCEPTION 'Project research state changed' USING ERRCODE='40001';END IF;
 RETURN jsonb_build_object('state','research_pending','revision',(r->>'revision')::bigint,'request',p_request);
END $f$;

COMMIT;
