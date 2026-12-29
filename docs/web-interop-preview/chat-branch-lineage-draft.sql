-- Default-disabled canonical ordinary branch lineage. No new dispatch or registration in production.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN chat_branch_ready boolean NOT NULL DEFAULT false;
CREATE SCHEMA ravdic_chat_branch_private;
REVOKE ALL ON SCHEMA ravdic_chat_branch_private FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
CREATE TABLE ravdic_chat_branch_private.branches(
 owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,chat_id uuid NOT NULL REFERENCES public.ai_chats(id) ON DELETE CASCADE,branch_id uuid NOT NULL,parent_id uuid,fork_message_id uuid REFERENCES public.ai_messages(id) ON DELETE CASCADE,
 prefix_length int NOT NULL CHECK(prefix_length BETWEEN 0 AND 10000),head_length int NOT NULL CHECK(head_length BETWEEN prefix_length AND 10000),depth int NOT NULL CHECK(depth BETWEEN 0 AND 16),
 label text NOT NULL CHECK(length(btrim(label)) BETWEEN 1 AND 120 AND octet_length(label)<=480),created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(owner_id,chat_id,branch_id),FOREIGN KEY(owner_id,chat_id,parent_id) REFERENCES ravdic_chat_branch_private.branches(owner_id,chat_id,branch_id) ON DELETE CASCADE,
 CHECK((parent_id IS NULL AND fork_message_id IS NULL AND prefix_length=0 AND depth=0) OR (parent_id IS NOT NULL AND parent_id<>branch_id AND depth>0 AND ((prefix_length=0 AND fork_message_id IS NULL) OR (prefix_length>0 AND fork_message_id IS NOT NULL))))
);
CREATE UNIQUE INDEX one_root ON ravdic_chat_branch_private.branches(owner_id,chat_id) WHERE parent_id IS NULL;
CREATE TABLE ravdic_chat_branch_private.members(
 owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,seq_no int NOT NULL CHECK(seq_no BETWEEN 1 AND 10000),message_id uuid NOT NULL REFERENCES public.ai_messages(id) ON DELETE CASCADE,content_digest bytea NOT NULL CHECK(octet_length(content_digest)=32),
 PRIMARY KEY(owner_id,chat_id,branch_id,seq_no),UNIQUE(owner_id,chat_id,message_id),FOREIGN KEY(owner_id,chat_id,branch_id) REFERENCES ravdic_chat_branch_private.branches(owner_id,chat_id,branch_id) ON DELETE CASCADE
);
CREATE TABLE ravdic_chat_branch_private.receipts(owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,request_id uuid NOT NULL,fingerprint bytea NOT NULL,revision bigint NOT NULL,PRIMARY KEY(owner_id,request_id),FOREIGN KEY(owner_id,chat_id,branch_id) REFERENCES ravdic_chat_branch_private.branches(owner_id,chat_id,branch_id) ON DELETE CASCADE);
ALTER TABLE ravdic_chat_branch_private.branches ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_chat_branch_private.members ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_chat_branch_private.receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_chat_branch_private FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
CREATE FUNCTION ravdic_chat_branch_private.message_digest(m public.ai_messages) RETURNS bytea
LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT sha256(convert_to(jsonb_build_array(m.id,m.chat_id,m.role,m.content,m.created_at,m.attachments,m.research_job_id,m.citations)::text,'UTF8'))
$f$;
-- Explicit ancestor cutoffs: each branch owns only its suffix, inherited rows have one original member.
CREATE FUNCTION ravdic_chat_branch_private.path(p_owner uuid,p_chat uuid,p_branch uuid)
RETURNS TABLE(seq_no int,message_id uuid,content_digest bytea)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 WITH RECURSIVE ancestors(branch_id,parent_id,prefix_length,lim,walk) AS (
  SELECT b.branch_id,b.parent_id,b.prefix_length,b.head_length,ARRAY[b.branch_id] FROM ravdic_chat_branch_private.branches b WHERE (b.owner_id,b.chat_id,b.branch_id)=(p_owner,p_chat,p_branch)
  UNION ALL
  SELECT b.branch_id,b.parent_id,b.prefix_length,least(a.lim,a.prefix_length),a.walk||b.branch_id FROM ancestors a
  JOIN ravdic_chat_branch_private.branches b ON b.owner_id=p_owner AND b.chat_id=p_chat AND b.branch_id=a.parent_id
  WHERE cardinality(a.walk)<17 AND NOT b.branch_id=ANY(a.walk)
 )
 SELECT m.seq_no,m.message_id,m.content_digest FROM ancestors a JOIN ravdic_chat_branch_private.members m ON m.owner_id=p_owner AND m.chat_id=p_chat AND m.branch_id=a.branch_id
 WHERE m.seq_no>a.prefix_length AND m.seq_no<=a.lim ORDER BY m.seq_no
$f$;
CREATE FUNCTION ravdic_chat_branch_private.proven(p_owner uuid,p_chat uuid,p_branch uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE n int;cnt int;distinct_seq int;distinct_ids int;mn int;mx int;good boolean;BEGIN
 SELECT b.head_length INTO n FROM ravdic_chat_branch_private.branches b JOIN public.ai_chats c ON c.id=b.chat_id AND c.user_id=b.owner_id JOIN ravdic_shared_route_private.heads h ON h.chat_id=c.id AND h.user_id=c.user_id AND h.state='active' WHERE (b.owner_id,b.chat_id,b.branch_id)=(p_owner,p_chat,p_branch);
 IF NOT FOUND THEN RETURN false;END IF;
 SELECT count(*),count(DISTINCT p.seq_no),count(DISTINCT p.message_id),min(p.seq_no),max(p.seq_no),coalesce(bool_and(m.id IS NOT NULL AND p.content_digest=ravdic_chat_branch_private.message_digest(m)),true)
 INTO cnt,distinct_seq,distinct_ids,mn,mx,good FROM ravdic_chat_branch_private.path(p_owner,p_chat,p_branch) p LEFT JOIN public.ai_messages m ON m.id=p.message_id AND m.chat_id=p_chat;
 RETURN good AND cnt=n AND distinct_seq=n AND distinct_ids=n AND (n=0 OR mn=1 AND mx=n);
END $f$;
CREATE FUNCTION ravdic_chat_branch_private.has_branches(p_owner uuid,p_chat uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.branches WHERE owner_id=p_owner AND chat_id=p_chat)
$f$;
-- Invariant: old whole-chat context cannot include sibling messages. This is independent of rollout flag.
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.context_window(p_owner uuid,p_chat uuid,p_last uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE recent jsonb;BEGIN
 IF ravdic_chat_branch_private.has_branches(p_owner,p_chat) THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 IF NOT ravdic_chat_memory_private.context_enabled(p_owner,p_chat) THEN RETURN ravdic_shared_route_private.context_recent_memory_v1(p_owner,p_chat,p_last,40);END IF;
 recent:=ravdic_shared_route_private.context_recent_memory_v1(p_owner,p_chat,p_last,28);
 IF recent->>'state'<>'ready' THEN RETURN recent;END IF;
 RETURN ravdic_chat_memory_private.augment(p_owner,p_chat,p_last,recent->'messages');
END $f$;
CREATE FUNCTION public.ai_chat_branch_list_v1(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;ready boolean;rows jsonb;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);SELECT chat_branch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat AND state='active';IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',branch_id,'parentId',parent_id,'forkMessageId',fork_message_id,'prefixLength',prefix_length,'messageCount',head_length,'label',label,'depth',depth) ORDER BY created_at,branch_id),'[]') INTO rows FROM ravdic_chat_branch_private.branches WHERE owner_id=u AND chat_id=p_chat;
 RETURN jsonb_build_object('state','ok','revision',h.revision,'dispatchReady',false,'branches',rows);
END $f$;
CREATE FUNCTION public.ai_chat_branch_create_v1(p_expected uuid,p_chat uuid,p_request uuid,p_revision bigint,p_branch uuid,p_parent uuid,p_anchor uuid,p_label text,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;pr ravdic_chat_branch_private.branches%ROWTYPE;receipt ravdic_chat_branch_private.receipts%ROWTYPE;ready boolean;fp bytea;prefix int;dep int;n int;nr bigint;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);SELECT chat_branch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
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
CREATE FUNCTION public.ai_chat_branch_read_v1(p_expected uuid,p_chat uuid,p_branch uuid,p_revision bigint,p_after int,p_limit int) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;b ravdic_chat_branch_private.branches%ROWTYPE;ready boolean;rows jsonb;good boolean;next int;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);SELECT chat_branch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_after IS NULL OR p_after<0 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 30 OR p_revision IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat AND state='active';IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 SELECT * INTO b FROM ravdic_chat_branch_private.branches WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF p_after>b.head_length OR NOT ravdic_chat_branch_private.proven(u,p_chat,p_branch) THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('position',p.seq_no,'id',m.id,'role',m.role,'content',m.content,'createdAt',m.created_at,'attachments',m.attachments,'researchJobId',m.research_job_id,'citations',m.citations) ORDER BY p.seq_no),'[]'),coalesce(bool_and(ravdic_shared_route_private.verify_rich_history_message(u,p_chat,m.id)),true) INTO rows,good
 FROM ravdic_chat_branch_private.path(u,p_chat,p_branch) p JOIN public.ai_messages m ON m.id=p.message_id AND m.chat_id=p_chat WHERE p.seq_no>p_after AND p.seq_no<=p_after+p_limit;
 IF NOT good OR octet_length(rows::text)>250000 THEN RETURN jsonb_build_object('state','unsupported_context','revision',h.revision);END IF;
 next:=CASE WHEN p_after+jsonb_array_length(rows)<b.head_length THEN p_after+jsonb_array_length(rows) ELSE NULL END;
 RETURN jsonb_build_object('state','ok','revision',h.revision,'branchId',p_branch,'messages',rows,'next',next);
END $f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_chat_branch_private FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
GRANT USAGE ON SCHEMA ravdic_chat_branch_private TO ravdic_shared_writer,ravdic_shared_settler;
GRANT EXECUTE ON FUNCTION ravdic_chat_branch_private.has_branches(uuid,uuid) TO ravdic_shared_writer,ravdic_shared_settler;
REVOKE ALL ON FUNCTION public.ai_chat_branch_list_v1(uuid,uuid),public.ai_chat_branch_create_v1(uuid,uuid,uuid,bigint,uuid,uuid,uuid,text,boolean),public.ai_chat_branch_read_v1(uuid,uuid,uuid,bigint,int,int) FROM PUBLIC,anon,authenticated,service_role;
-- No authenticated or service writes granted. A separate branch-dispatch contract must bind
-- selected branch, user message, exact ancestors, context digest, wallet and settlement.
ROLLBACK;
