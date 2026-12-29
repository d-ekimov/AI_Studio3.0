-- Branch-specific canonical turn wrapping. No provider, grants, or commercial activation.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN chat_branch_dispatch_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_chat_branch_private.bindings(
 owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,request_id uuid NOT NULL,user_message_id uuid NOT NULL,
 PRIMARY KEY(owner_id,request_id),UNIQUE(owner_id,chat_id,user_message_id),
 FOREIGN KEY(owner_id,chat_id,branch_id) REFERENCES ravdic_chat_branch_private.branches(owner_id,chat_id,branch_id) ON DELETE CASCADE,
 FOREIGN KEY(owner_id,request_id) REFERENCES ravdic_shared_route_private.turns(user_id,request_id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED
);
-- Transaction-private capability, not a caller-controlled GUC. No direct grants.
CREATE TABLE ravdic_chat_branch_private.operation_guard(tx bigint PRIMARY KEY,owner_id uuid NOT NULL,request_id uuid NOT NULL,operation text NOT NULL CHECK(operation IN('prepare','claim','cancel','settle')),FOREIGN KEY(owner_id,request_id) REFERENCES ravdic_chat_branch_private.bindings(owner_id,request_id) ON DELETE CASCADE);
-- Future independent verified finance reserve proof; no writer/grants are installed.
CREATE TABLE ravdic_chat_branch_private.reserve_proof(
 owner_id uuid NOT NULL,request_id uuid NOT NULL,session_id uuid NOT NULL,wallet_usage_id uuid NOT NULL UNIQUE,context_digest bytea NOT NULL CHECK(octet_length(context_digest)=32),used boolean NOT NULL DEFAULT false,
 PRIMARY KEY(owner_id,request_id),FOREIGN KEY(owner_id,request_id) REFERENCES ravdic_chat_branch_private.bindings(owner_id,request_id) ON DELETE CASCADE
);
ALTER TABLE ravdic_chat_branch_private.bindings ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_chat_branch_private.operation_guard ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_chat_branch_private.reserve_proof ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_chat_branch_private.bindings,ravdic_chat_branch_private.operation_guard,ravdic_chat_branch_private.reserve_proof FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
CREATE FUNCTION ravdic_chat_branch_private.branch_context(p_owner uuid,p_chat uuid,p_last uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_chat_branch_private.bindings%ROWTYPE;op text;n int;in_path boolean;contents jsonb;good boolean;size bigint;fcount int;fbytes bigint;BEGIN
 SELECT bind.* INTO b FROM ravdic_chat_branch_private.operation_guard opg JOIN ravdic_chat_branch_private.bindings bind ON bind.owner_id=opg.owner_id AND bind.request_id=opg.request_id WHERE opg.tx=txid_current() AND bind.owner_id=p_owner AND bind.chat_id=p_chat AND bind.user_message_id=p_last AND opg.operation IN('prepare','claim');
 IF NOT FOUND THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT operation INTO op FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current() AND owner_id=b.owner_id AND request_id=b.request_id;
 IF NOT ravdic_chat_branch_private.proven(p_owner,p_chat,b.branch_id) THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT head_length INTO n FROM ravdic_chat_branch_private.branches WHERE owner_id=p_owner AND chat_id=p_chat AND branch_id=b.branch_id;
 SELECT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.path(p_owner,p_chat,b.branch_id) WHERE seq_no=n AND message_id=p_last) INTO in_path;
 IF op='claim' AND NOT in_path OR op='prepare' AND in_path THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 IF NOT in_path THEN n:=n+1;END IF;
 WITH eligible AS (
  SELECT p.seq_no,p.message_id FROM ravdic_chat_branch_private.path(p_owner,p_chat,b.branch_id) p WHERE p.seq_no>n-40
  UNION ALL SELECT n,p_last WHERE NOT in_path
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',m.id,'role',m.role,'content',m.content,'attachments',m.attachments,'research_job_id',m.research_job_id,'citations',m.citations) ORDER BY e.seq_no),'[]'),coalesce(bool_and(m.role IN('user','assistant') AND octet_length(m.content) BETWEEN 1 AND 12000 AND length(btrim(m.content))>0 AND ravdic_shared_route_private.verify_rich_history_message(p_owner,p_chat,m.id)),false),coalesce(sum(octet_length(m.content)),0)
 INTO contents,good,size FROM eligible e JOIN public.ai_messages m ON m.id=e.message_id AND m.chat_id=p_chat;
 IF NOT good OR size>60000 OR jsonb_array_length(contents)<>least(n,40) OR contents->-1->>'id' IS DISTINCT FROM p_last::text OR contents->-1->>'role' IS DISTINCT FROM 'user' THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT count(*),coalesce(sum(bytes),0) INTO fcount,fbytes FROM (SELECT DISTINCT a->>'path' AS path,(a->>'size')::bigint AS bytes FROM jsonb_array_elements(contents) m CROSS JOIN LATERAL jsonb_array_elements(m->'attachments') a) refs;
 IF fcount>8 OR fbytes>20971520 THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 RETURN jsonb_build_object('state','ready','messages',contents);
END $f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.context_window(p_owner uuid,p_chat uuid,p_last uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE recent jsonb;BEGIN
 IF ravdic_chat_branch_private.has_branches(p_owner,p_chat) THEN RETURN ravdic_chat_branch_private.branch_context(p_owner,p_chat,p_last);END IF;
 IF NOT ravdic_chat_memory_private.context_enabled(p_owner,p_chat) THEN RETURN ravdic_shared_route_private.context_recent_memory_v1(p_owner,p_chat,p_last,40);END IF;
 recent:=ravdic_shared_route_private.context_recent_memory_v1(p_owner,p_chat,p_last,28);
 IF recent->>'state'<>'ready' THEN RETURN recent;END IF;
 RETURN ravdic_chat_memory_private.augment(p_owner,p_chat,p_last,recent->'messages');
END $f$;
CREATE FUNCTION ravdic_chat_branch_private.append_member(p_owner uuid,p_chat uuid,p_branch uuid,p_message uuid,p_role text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE n int;d bytea;BEGIN
 SELECT head_length INTO n FROM ravdic_chat_branch_private.branches WHERE owner_id=p_owner AND chat_id=p_chat AND branch_id=p_branch FOR UPDATE;
 IF NOT FOUND OR n>=10000 OR NOT ravdic_chat_branch_private.proven(p_owner,p_chat,p_branch) THEN RAISE EXCEPTION 'branch member mismatch' USING ERRCODE='42501';END IF;
 SELECT ravdic_chat_branch_private.message_digest(m) INTO d FROM public.ai_messages m WHERE m.id=p_message AND m.chat_id=p_chat AND m.role=p_role;
 IF NOT FOUND THEN RAISE EXCEPTION 'branch message mismatch' USING ERRCODE='42501';END IF;
 INSERT INTO ravdic_chat_branch_private.members VALUES(p_owner,p_chat,p_branch,n+1,p_message,d);
 UPDATE ravdic_chat_branch_private.branches SET head_length=n+1 WHERE owner_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
END $f$;
CREATE FUNCTION ravdic_chat_branch_private.guard_turn() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_chat_branch_private.bindings%ROWTYPE;op text;BEGIN
 IF NOT ravdic_chat_branch_private.has_branches(NEW.user_id,NEW.chat_id) THEN RETURN NEW;END IF;
 SELECT * INTO b FROM ravdic_chat_branch_private.bindings WHERE owner_id=NEW.user_id AND request_id=NEW.request_id AND chat_id=NEW.chat_id AND user_message_id=NEW.user_message_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'unbound branch turn' USING ERRCODE='42501';END IF;
 SELECT operation INTO op FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current() AND owner_id=b.owner_id AND request_id=b.request_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'branch turn capability required' USING ERRCODE='42501';END IF;
 IF TG_OP='INSERT' THEN
  IF op<>'prepare' OR NEW.state<>'prepared' THEN RAISE EXCEPTION 'branch prepare mismatch' USING ERRCODE='42501';END IF;
  PERFORM ravdic_chat_branch_private.append_member(b.owner_id,b.chat_id,b.branch_id,NEW.user_message_id,'user');
 ELSIF NEW.state IS DISTINCT FROM OLD.state THEN
  IF NOT ((op='claim' AND OLD.state='prepared' AND NEW.state='claimed') OR (op='cancel' AND OLD.state='prepared' AND NEW.state='cancelled') OR (op='settle' AND OLD.state IN('claimed','unknown') AND NEW.state IN('settled','cancelled','unknown','reconcile'))) THEN RAISE EXCEPTION 'branch transition mismatch' USING ERRCODE='42501';END IF;
  IF NEW.state='settled' THEN PERFORM ravdic_chat_branch_private.append_member(b.owner_id,b.chat_id,b.branch_id,NEW.assistant_message_id,'assistant');END IF;
 END IF;RETURN NEW;
END $f$;
CREATE TRIGGER ravdic_branch_turn_binding AFTER INSERT OR UPDATE OF state ON ravdic_shared_route_private.turns FOR EACH ROW EXECUTE FUNCTION ravdic_chat_branch_private.guard_turn();
CREATE FUNCTION public.ai_chat_branch_turn_prepare_v1(p_expected uuid,p_chat uuid,p_branch uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_response_length text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;b ravdic_chat_branch_private.bindings%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;r jsonb;existing boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT chat_branch_ready AND chat_branch_dispatch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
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
  IF EXISTS(SELECT 1 FROM ravdic_chat_memory_private.settings WHERE owner_id=u AND chat_id=p_chat AND context_enabled) OR EXISTS(SELECT 1 FROM ravdic_chat_profile_private.profiles WHERE owner_id=u AND chat_id=p_chat AND system_instructions<>'') THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
  INSERT INTO ravdic_chat_branch_private.bindings VALUES(u,p_chat,p_branch,p_request,p_message);
 END IF;
 INSERT INTO ravdic_chat_branch_private.operation_guard VALUES(txid_current(),u,p_request,'prepare');
 r:=public.ai_shared_turn_prepare_v2(u,p_chat,p_request,p_message,p_revision,p_model,p_text,p_response_length);
 DELETE FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current();
 IF NOT existing AND r->>'state'<>'prepared' THEN DELETE FROM ravdic_chat_branch_private.bindings WHERE owner_id=u AND request_id=p_request;END IF;
 RETURN r;
END $f$;
CREATE FUNCTION public.ai_chat_branch_turn_claim_v1(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r jsonb;ready boolean;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT chat_branch_ready AND chat_branch_dispatch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 IF NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.bindings b WHERE (b.owner_id,b.chat_id,b.branch_id,b.request_id)=(p_owner,p_chat,p_branch,p_request)) THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.reserve_proof p JOIN ravdic_shared_route_private.turns t ON t.user_id=p.owner_id AND t.request_id=p.request_id WHERE p.owner_id=p_owner AND p.request_id=p_request AND p.session_id=p_session AND p.context_digest=t.context_digest AND NOT p.used) THEN RETURN jsonb_build_object('state','reserve_unverified');END IF;
 INSERT INTO ravdic_chat_branch_private.operation_guard VALUES(txid_current(),p_owner,p_request,'claim');
 r:=public.ai_shared_turn_claim_v2(p_owner,p_session,p_aal,p_chat,p_request);
 DELETE FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current();
 IF r->>'state'='admitted' THEN UPDATE ravdic_chat_branch_private.reserve_proof SET used=true WHERE owner_id=p_owner AND request_id=p_request;END IF;
 RETURN r;
END $f$;
CREATE FUNCTION public.ai_chat_branch_turn_cancel_v1(p_expected uuid,p_chat uuid,p_branch uuid,p_request uuid,p_revision bigint,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;r jsonb;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 IF NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.bindings b WHERE (b.owner_id,b.chat_id,b.branch_id,b.request_id)=(u,p_chat,p_branch,p_request)) THEN RETURN jsonb_build_object('state','not_found');END IF;
 INSERT INTO ravdic_chat_branch_private.operation_guard VALUES(txid_current(),u,p_request,'cancel');
 r:=public.ai_shared_turn_cancel_v2(u,p_chat,p_request,p_revision,p_confirmed);
 DELETE FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current();RETURN r;
END $f$;
CREATE FUNCTION public.ai_chat_branch_turn_settle_v1(p_owner uuid,p_chat uuid,p_branch uuid,p_request uuid,p_claim uuid,p_outcome text,p_response text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r jsonb;BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 IF NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.bindings b JOIN ravdic_chat_branch_private.reserve_proof p ON (p.owner_id,p.request_id)=(b.owner_id,b.request_id) WHERE (b.owner_id,b.chat_id,b.branch_id,b.request_id)=(p_owner,p_chat,p_branch,p_request) AND p.used) THEN RETURN jsonb_build_object('state','not_found');END IF;
 INSERT INTO ravdic_chat_branch_private.operation_guard VALUES(txid_current(),p_owner,p_request,'settle');
 r:=public.ai_shared_turn_settle_v2(p_owner,p_chat,p_request,p_claim,p_outcome,p_response);
 DELETE FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current();RETURN r;
END $f$;
REVOKE ALL ON FUNCTION ravdic_chat_branch_private.branch_context(uuid,uuid,uuid),ravdic_chat_branch_private.append_member(uuid,uuid,uuid,uuid,text),ravdic_chat_branch_private.guard_turn() FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
GRANT EXECUTE ON FUNCTION ravdic_chat_branch_private.branch_context(uuid,uuid,uuid) TO ravdic_shared_writer,ravdic_shared_settler;
REVOKE ALL ON FUNCTION public.ai_chat_branch_turn_prepare_v1(uuid,uuid,uuid,uuid,uuid,bigint,text,text,text),public.ai_chat_branch_turn_claim_v1(uuid,uuid,text,uuid,uuid,uuid),public.ai_chat_branch_turn_cancel_v1(uuid,uuid,uuid,uuid,bigint,boolean),public.ai_chat_branch_turn_settle_v1(uuid,uuid,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
-- Fixture-only reserve proof is not an implemented wallet bridge. No writer until actual billing integration.
ROLLBACK;
