-- Branch-specific pending and receipt-safe owner recovery. No provider wiring.
BEGIN;
CREATE FUNCTION public.ai_chat_branch_pending_v1(p_expected uuid,p_chat uuid,p_branch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;t ravdic_shared_route_private.turns%ROWTYPE;b ravdic_chat_branch_private.bindings%ROWTYPE;ready boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT chat_branch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat AND state='active';
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) OR NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.branches WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled');
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO b FROM ravdic_chat_branch_private.bindings WHERE owner_id=u AND chat_id=p_chat AND request_id=t.request_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','integrity_conflict');END IF;
 IF b.branch_id<>p_branch THEN RETURN jsonb_build_object('state','other_branch_pending','revision',h.revision);END IF;
 RETURN jsonb_build_object('state',t.state,'branchId',p_branch,'requestId',t.request_id,'revision',coalesce(t.settled_revision,t.prepared_revision),'model',t.model,'responseLength',t.response_length);
END $f$;
CREATE FUNCTION public.ai_chat_branch_turn_status_v1(p_expected uuid,p_chat uuid,p_branch uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;t ravdic_shared_route_private.turns%ROWTYPE;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT turns.* INTO t FROM ravdic_shared_route_private.turns turns JOIN ravdic_chat_branch_private.bindings b ON b.owner_id=turns.user_id AND b.request_id=turns.request_id WHERE (b.owner_id,b.chat_id,b.branch_id,b.request_id)=(u,p_chat,p_branch,p_request);
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 RETURN jsonb_build_object('state',t.state,'branchId',p_branch,'requestId',p_request,'revision',coalesce(t.settled_revision,t.prepared_revision),'model',t.model,'responseLength',t.response_length);
END $f$;
CREATE OR REPLACE FUNCTION public.ai_chat_branch_dispatch_status_v1(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.turns%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;ready boolean;ctx jsonb;bytes bigint;files int;msg_count int;sys bigint;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT branch_client_writes_ready AND branch_gateway_ready AND chat_branch_ready AND chat_branch_dispatch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT turns.* INTO t FROM ravdic_shared_route_private.turns turns JOIN ravdic_chat_branch_private.bindings b ON b.owner_id=turns.user_id AND b.request_id=turns.request_id
 WHERE (b.owner_id,b.chat_id,b.branch_id,b.request_id)=(p_owner,p_chat,p_branch,p_request);
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state<>'prepared' THEN RETURN jsonb_build_object('state',t.state,'branchId',p_branch,'requestId',p_request,'revision',coalesce(t.settled_revision,t.prepared_revision));END IF;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat AND state='active';
 IF NOT FOUND OR h.revision<>t.prepared_revision THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 INSERT INTO ravdic_chat_branch_private.operation_guard VALUES(txid_current(),p_owner,p_request,'claim');
 ctx:=ravdic_chat_branch_private.branch_context(p_owner,p_chat,t.user_message_id);
 DELETE FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current();
 IF ctx->>'state'<>'ready' OR sha256(convert_to((ctx->'messages')::text,'UTF8')) IS DISTINCT FROM t.context_digest THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 SELECT coalesce(sum(octet_length(m->>'content')),0),coalesce(sum(jsonb_array_length(m->'attachments')),0),count(*),coalesce(sum(CASE WHEN m->>'role'='system' THEN octet_length(m->>'content') ELSE 0 END),0) INTO bytes,files,msg_count,sys FROM jsonb_array_elements(ctx->'messages') m;
 RETURN jsonb_build_object('state','prepared','branchId',p_branch,'requestId',p_request,'revision',t.prepared_revision,'model',t.model,'responseLength',t.response_length,'contextDigest',encode(t.context_digest,'hex'),'utf8Bytes',bytes,'messageCount',msg_count,'attachmentCount',files,'systemBytes',sys);
END $f$;
CREATE OR REPLACE FUNCTION public.ai_chat_branch_turn_claim_v1(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r jsonb;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT branch_client_writes_ready AND branch_gateway_ready AND chat_branch_ready AND chat_branch_dispatch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 IF NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.bindings b WHERE (b.owner_id,b.chat_id,b.branch_id,b.request_id)=(p_owner,p_chat,p_branch,p_request)) THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.reserve_proof p JOIN ravdic_shared_route_private.turns t ON t.user_id=p.owner_id AND t.request_id=p.request_id WHERE p.owner_id=p_owner AND p.request_id=p_request AND p.session_id=p_session AND p.context_digest=t.context_digest AND NOT p.used) THEN RETURN jsonb_build_object('state','reserve_unverified');END IF;
 INSERT INTO ravdic_chat_branch_private.operation_guard VALUES(txid_current(),p_owner,p_request,'claim');
 r:=public.ai_shared_turn_claim_v2(p_owner,p_session,p_aal,p_chat,p_request);
 DELETE FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current();
 IF r->>'state'='admitted' THEN UPDATE ravdic_chat_branch_private.reserve_proof SET used=true WHERE owner_id=p_owner AND request_id=p_request;r:=r||jsonb_build_object('branchId',p_branch);END IF;
 RETURN r;
END $f$;

REVOKE ALL ON FUNCTION public.ai_chat_branch_pending_v1(uuid,uuid,uuid),public.ai_chat_branch_turn_status_v1(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
-- Existing exact cancellation and settlement remain available after dispatch flags off;
-- never dispatch or retry a provider on a status read.
ROLLBACK;
