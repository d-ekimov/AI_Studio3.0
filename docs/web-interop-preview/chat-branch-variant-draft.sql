-- Closed branch write capability and exact ordinary text variant preparation.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN branch_client_writes_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_chat_branch_private.variants(
 owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,source_branch_id uuid NOT NULL,source_message_id uuid NOT NULL REFERENCES public.ai_messages(id) ON DELETE CASCADE,
 request_id uuid NOT NULL,target_message_id uuid NOT NULL REFERENCES public.ai_messages(id) ON DELETE CASCADE,fingerprint bytea NOT NULL,revision bigint NOT NULL,
 PRIMARY KEY(owner_id,request_id),UNIQUE(owner_id,chat_id,branch_id),
 FOREIGN KEY(owner_id,chat_id,branch_id) REFERENCES ravdic_chat_branch_private.branches(owner_id,chat_id,branch_id) ON DELETE CASCADE,
 FOREIGN KEY(owner_id,chat_id,source_branch_id) REFERENCES ravdic_chat_branch_private.branches(owner_id,chat_id,branch_id) ON DELETE CASCADE,
 FOREIGN KEY(owner_id,request_id) REFERENCES ravdic_chat_branch_private.bindings(owner_id,request_id) ON DELETE CASCADE
);
ALTER TABLE ravdic_chat_branch_private.variants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_chat_branch_private.variants FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
CREATE FUNCTION public.ai_chat_branch_capability_v1(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;ready boolean;write_ready boolean;memory_ready boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT chat_branch_ready,chat_branch_ready AND chat_branch_dispatch_ready AND branch_gateway_ready AND branch_client_writes_ready,branch_prompt_ready INTO ready,write_ready,memory_ready FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat AND state='active';
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 RETURN jsonb_build_object('state','ok','revision',h.revision,'registered',ravdic_chat_branch_private.has_branches(u,p_chat),'createReady',write_ready,'dispatchReady',write_ready,'memoryReady',memory_ready);
END $f$;
CREATE OR REPLACE FUNCTION public.ai_chat_branch_create_v1(p_expected uuid,p_chat uuid,p_request uuid,p_revision bigint,p_branch uuid,p_parent uuid,p_anchor uuid,p_label text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;pr ravdic_chat_branch_private.branches%ROWTYPE;receipt ravdic_chat_branch_private.receipts%ROWTYPE;ready boolean;fp bytea;prefix int;dep int;n int;nr bigint;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);SELECT chat_branch_ready AND chat_branch_dispatch_ready AND branch_gateway_ready AND branch_client_writes_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_revision IS NULL OR p_branch IS NULL OR p_label IS NULL OR length(btrim(p_label)) NOT BETWEEN 1 AND 120 OR octet_length(p_label)>480 OR p_confirmed IS DISTINCT FROM true OR p_branch=p_parent OR p_parent IS NULL AND p_anchor IS NOT NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR h.state<>'active' OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 fp:=sha256(convert_to(jsonb_build_array(p_chat,p_revision,p_branch,p_parent,p_anchor,p_label)::text,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended('chat-branch:'||u||':'||p_request,0));
 SELECT * INTO receipt FROM ravdic_chat_branch_private.receipts WHERE owner_id=u AND request_id=p_request;
 IF FOUND THEN RETURN jsonb_build_object('state',CASE WHEN receipt.chat_id=p_chat AND receipt.branch_id=p_branch AND receipt.fingerprint=fp THEN 'replayed' ELSE 'request_conflict' END,'revision',receipt.revision);END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending','revision',h.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_chat_branch_private.branches WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch) THEN RETURN jsonb_build_object('state','request_conflict','revision',h.revision);END IF;
 IF (SELECT count(*) FROM ravdic_chat_branch_private.branches WHERE owner_id=u AND chat_id=p_chat)>=100 THEN RETURN jsonb_build_object('state','capacity','revision',h.revision);END IF;
 IF p_parent IS NULL THEN
  IF ravdic_chat_branch_private.has_branches(u,p_chat) OR NOT ravdic_chat_memory_private.linear_proven(u,p_chat,NULL) THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;
  SELECT count(*) INTO n FROM public.ai_messages WHERE chat_id=p_chat;
  IF n>10000 OR EXISTS(SELECT 1 FROM public.ai_messages m WHERE m.chat_id=p_chat AND NOT ravdic_shared_route_private.verify_rich_history_message(u,p_chat,m.id)) THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;
  INSERT INTO ravdic_chat_branch_private.branches(owner_id,chat_id,branch_id,parent_id,fork_message_id,prefix_length,head_length,depth,label) VALUES(u,p_chat,p_branch,NULL,NULL,0,n,0,btrim(p_label));
  INSERT INTO ravdic_chat_branch_private.members SELECT u,p_chat,p_branch,row_number() OVER(ORDER BY m.created_at,m.id)::int,m.id,ravdic_chat_branch_private.message_digest(m) FROM public.ai_messages m WHERE m.chat_id=p_chat;
 ELSE
  SELECT * INTO pr FROM ravdic_chat_branch_private.branches WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_parent;
  IF NOT FOUND OR NOT ravdic_chat_branch_private.proven(u,p_chat,p_parent) THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;
  dep:=pr.depth+1;IF dep>16 THEN RETURN jsonb_build_object('state','capacity','revision',h.revision);END IF;
  IF p_anchor IS NULL THEN prefix:=0;ELSE SELECT seq_no INTO prefix FROM ravdic_chat_branch_private.path(u,p_chat,p_parent) WHERE message_id=p_anchor;IF NOT FOUND THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;END IF;
  INSERT INTO ravdic_chat_branch_private.branches(owner_id,chat_id,branch_id,parent_id,fork_message_id,prefix_length,head_length,depth,label) VALUES(u,p_chat,p_branch,p_parent,p_anchor,prefix,prefix,dep,btrim(p_label));
 END IF;
 nr:=h.revision+1;UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=u AND chat_id=p_chat;
 INSERT INTO ravdic_chat_branch_private.receipts VALUES(u,p_chat,p_branch,p_request,fp,nr);
 RETURN jsonb_build_object('state','saved','revision',nr);
END $f$;

CREATE OR REPLACE FUNCTION public.ai_chat_branch_turn_prepare_v1(p_expected uuid,p_chat uuid,p_branch uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_response_length text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;b ravdic_chat_branch_private.bindings%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;r jsonb;existing boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT chat_branch_ready AND chat_branch_dispatch_ready AND branch_gateway_ready AND branch_client_writes_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_chat IS NULL OR p_branch IS NULL OR p_request IS NULL OR p_message IS NULL OR p_revision IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR h.state<>'active' OR NOT ravdic_chat_branch_private.proven(u,p_chat,p_branch) THEN RETURN jsonb_build_object('state','lineage_unverified');END IF;
 SELECT * INTO b FROM ravdic_chat_branch_private.bindings WHERE owner_id=u AND request_id=p_request;existing:=FOUND;
 IF existing AND (b.chat_id<>p_chat OR b.branch_id<>p_branch OR b.user_message_id<>p_message) OR NOT existing AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request) THEN RETURN jsonb_build_object('state','request_conflict');END IF;
 IF NOT existing THEN
  IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
  -- Do not silently drop enabled chat memory or stored instructions while branch-aware routing is pending.
  IF ravdic_chat_branch_private.prompt_policy(u,p_chat,p_branch)->>'state'<>'ready' THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
  INSERT INTO ravdic_chat_branch_private.bindings VALUES(u,p_chat,p_branch,p_request,p_message);
 END IF;
 INSERT INTO ravdic_chat_branch_private.operation_guard VALUES(txid_current(),u,p_request,'prepare');
 r:=public.ai_shared_turn_prepare_v2(u,p_chat,p_request,p_message,p_revision,p_model,p_text,p_response_length);
 DELETE FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current();
 IF NOT existing AND r->>'state'<>'prepared' THEN DELETE FROM ravdic_chat_branch_private.bindings WHERE owner_id=u AND request_id=p_request;END IF;
 RETURN r;
END $f$;

CREATE FUNCTION public.ai_chat_branch_variant_prepare_v1(p_expected uuid,p_chat uuid,p_source_branch uuid,p_source_message uuid,p_branch uuid,p_create_request uuid,p_request uuid,p_new_message uuid,p_revision bigint,p_label text,p_model text,p_response_length text,p_branch_memory text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;h ravdic_shared_route_private.heads%ROWTYPE;v ravdic_chat_branch_private.variants%ROWTYPE;m public.ai_messages%ROWTYPE;pos int;anchor uuid;fp bytea;r jsonb;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT chat_branch_ready AND chat_branch_dispatch_ready AND branch_gateway_ready AND branch_client_writes_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_chat IS NULL OR p_source_branch IS NULL OR p_source_message IS NULL OR p_branch IS NULL OR p_create_request IS NULL OR p_request IS NULL OR p_new_message IS NULL OR p_revision IS NULL OR p_label IS NULL OR p_model IS NULL OR p_response_length IS NULL OR p_branch_memory IS NULL OR p_branch_memory NOT IN('off','branch_only') OR p_confirmed IS DISTINCT FROM true OR p_branch=p_source_branch OR p_create_request=p_request OR p_new_message=p_source_message THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR h.state<>'active' OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 fp:=sha256(convert_to(jsonb_build_array(p_chat,p_source_branch,p_source_message,p_branch,p_create_request,p_request,p_new_message,p_revision,p_label,p_model,p_response_length,p_branch_memory)::text,'UTF8'));
 SELECT * INTO v FROM ravdic_chat_branch_private.variants WHERE owner_id=u AND request_id=p_request;
 IF FOUND THEN IF v.chat_id<>p_chat OR v.fingerprint<>fp THEN RETURN jsonb_build_object('state','request_conflict');END IF;RETURN jsonb_build_object('state','replayed','revision',v.revision,'branchId',v.branch_id,'requestId',v.request_id);END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 IF NOT ravdic_chat_branch_private.proven(u,p_chat,p_source_branch) THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;
 SELECT seq_no INTO pos FROM ravdic_chat_branch_private.path(u,p_chat,p_source_branch) WHERE message_id=p_source_message;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;
 SELECT * INTO m FROM public.ai_messages WHERE id=p_source_message AND chat_id=p_chat AND role='user';
 IF NOT FOUND OR octet_length(m.content) NOT BETWEEN 1 AND 12000 OR m.attachments IS DISTINCT FROM '[]'::jsonb OR m.citations IS DISTINCT FROM '[]'::jsonb OR m.research_job_id IS NOT NULL OR position('[AI_STUDIO_PROJECT_V1]' IN m.content)>0 THEN RETURN jsonb_build_object('state','unsupported_context','revision',h.revision);END IF;
 -- Variant is one visible copy of the exact source user prompt in a new branch.
 -- The child inherits only the prefix before that prompt, never its original answer.
 IF pos>1 THEN SELECT message_id INTO anchor FROM ravdic_chat_branch_private.path(u,p_chat,p_source_branch) WHERE seq_no=pos-1;IF NOT FOUND THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;END IF;
 BEGIN
  r:=public.ai_chat_branch_create_v1(u,p_chat,p_create_request,p_revision,p_branch,p_source_branch,anchor,p_label,true);
  IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'variant create refused' USING ERRCODE='P0002';END IF;
  INSERT INTO ravdic_chat_branch_private.memory_settings(owner_id,chat_id,branch_id,configured,enabled) VALUES(u,p_chat,p_branch,true,p_branch_memory='branch_only');
  r:=public.ai_chat_branch_turn_prepare_v1(u,p_chat,p_branch,p_request,p_new_message,p_revision+1,p_model,m.content,p_response_length);
  IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'variant prepare refused' USING ERRCODE='P0002';END IF;
  INSERT INTO ravdic_chat_branch_private.variants VALUES(u,p_chat,p_branch,p_source_branch,p_source_message,p_request,p_new_message,fp,(r->>'revision')::bigint);
 EXCEPTION WHEN no_data_found THEN RETURN jsonb_build_object('state','variant_not_prepared','reason',coalesce(r->>'state','invalid'),'revision',h.revision);WHEN unique_violation THEN RETURN jsonb_build_object('state','request_conflict','revision',h.revision);END;
 RETURN jsonb_build_object('state','prepared','revision',(r->>'revision')::bigint,'branchId',p_branch,'requestId',p_request);
END $f$;
CREATE FUNCTION public.ai_chat_branch_variant_info_v1(p_expected uuid,p_chat uuid,p_branch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;v ravdic_chat_branch_private.variants%ROWTYPE;ready boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);SELECT chat_branch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 SELECT * INTO v FROM ravdic_chat_branch_private.variants WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 RETURN jsonb_build_object('state','ok','branchId',v.branch_id,'sourceBranchId',v.source_branch_id,'sourceMessageId',v.source_message_id,'targetMessageId',v.target_message_id,'requestId',v.request_id);
END $f$;
REVOKE ALL ON FUNCTION public.ai_chat_branch_capability_v1(uuid,uuid),public.ai_chat_branch_variant_prepare_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,uuid,bigint,text,text,text,text,boolean),public.ai_chat_branch_variant_info_v1(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
-- Candidate only. Variant preparation itself never invokes a provider. Exact wallet reserve and
-- gateway admission are still required, and this migration must remain disabled before real wiring.
ROLLBACK;
