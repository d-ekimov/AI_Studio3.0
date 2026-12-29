-- Rollback-only: explicit chat-local structured notes + deterministic earlier context.
-- Current canonical route is linear; existing schema has no branch membership. Reject unproven
-- legacy/branch history rather than silently mixing it. No model calls, no hidden summarization.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN chat_memory_ready boolean NOT NULL DEFAULT false,ADD COLUMN chat_memory_context_ready boolean NOT NULL DEFAULT false;
CREATE SCHEMA ravdic_chat_memory_private;
REVOKE ALL ON SCHEMA ravdic_chat_memory_private FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
CREATE TABLE ravdic_chat_memory_private.settings(
 owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,chat_id uuid PRIMARY KEY REFERENCES public.ai_chats(id) ON DELETE CASCADE,
 context_enabled boolean NOT NULL DEFAULT false,updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),UNIQUE(owner_id,chat_id)
);
CREATE TABLE ravdic_chat_memory_private.notes(
 owner_id uuid NOT NULL,chat_id uuid NOT NULL,note_id uuid NOT NULL,kind text NOT NULL CHECK(kind IN('fact','rule','character','event','preference','summary')),
 content text NOT NULL CHECK(length(btrim(content))>0 AND octet_length(content)<=1000),pinned boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(owner_id,chat_id,note_id),FOREIGN KEY(owner_id,chat_id) REFERENCES ravdic_chat_memory_private.settings(owner_id,chat_id) ON DELETE CASCADE
);
CREATE TABLE ravdic_chat_memory_private.receipts(
 owner_id uuid NOT NULL,chat_id uuid NOT NULL,request_id uuid NOT NULL,fingerprint bytea NOT NULL,revision bigint NOT NULL,PRIMARY KEY(owner_id,request_id),
 FOREIGN KEY(owner_id,chat_id) REFERENCES ravdic_chat_memory_private.settings(owner_id,chat_id) ON DELETE CASCADE
);
ALTER TABLE ravdic_chat_memory_private.settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_chat_memory_private.notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_chat_memory_private.receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_chat_memory_private FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;

-- Canonical settled turn provenance only; legacy, invalid role, foreign reference or future
-- unmodelled branch records must not become long-term context. Current last message is excluded
-- from membership checking because prepare inserts it before the turn row.
CREATE FUNCTION ravdic_chat_memory_private.linear_proven(p_owner uuid,p_chat uuid,p_last uuid DEFAULT NULL) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=p_owner) OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=p_chat AND state='active') THEN RETURN false;END IF;
 IF (SELECT count(*) FROM (SELECT 1 FROM public.ai_messages WHERE chat_id=p_chat LIMIT 10001) x)>10000 THEN RETURN false;END IF;
 RETURN NOT EXISTS(SELECT 1 FROM public.ai_messages m WHERE m.chat_id=p_chat AND m.id IS DISTINCT FROM p_last AND (
 m.role NOT IN('user','assistant') OR (SELECT count(*) FROM ravdic_shared_route_private.turns t WHERE t.user_id=p_owner AND t.chat_id=p_chat AND
 ((m.role='user' AND t.user_message_id=m.id AND t.state IN('settled','cancelled') AND t.prompt_digest=sha256(convert_to(m.content,'UTF8'))) OR
 (m.role='assistant' AND t.assistant_message_id=m.id AND t.state='settled' AND t.response_digest=sha256(convert_to(m.content,'UTF8')))))<>1))
 AND NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns t WHERE t.user_id=p_owner AND t.chat_id=p_chat AND t.state='settled' AND
 (NOT EXISTS(SELECT 1 FROM public.ai_messages m WHERE m.chat_id=p_chat AND m.id=t.user_message_id AND m.role='user' AND t.prompt_digest=sha256(convert_to(m.content,'UTF8'))) OR
 NOT EXISTS(SELECT 1 FROM public.ai_messages m WHERE m.chat_id=p_chat AND m.id=t.assistant_message_id AND m.role='assistant' AND t.response_digest=sha256(convert_to(m.content,'UTF8')))));
END $f$;
CREATE FUNCTION public.ai_chat_memory_read_v1(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;ready boolean;ctx boolean;enabled boolean;items jsonb;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT chat_memory_ready,chat_memory_context_ready INTO ready,ctx FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat AND state='active';
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT context_enabled INTO enabled FROM ravdic_chat_memory_private.settings WHERE owner_id=u AND chat_id=p_chat;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',note_id,'kind',kind,'content',content,'pinned',pinned,'createdAt',created_at,'updatedAt',updated_at) ORDER BY pinned DESC,created_at,note_id),'[]'::jsonb) INTO items FROM ravdic_chat_memory_private.notes WHERE owner_id=u AND chat_id=p_chat;
 RETURN jsonb_build_object('state','ok','revision',h.revision,'contextEnabled',coalesce(enabled,false),'contextReady',ctx,'linearProven',ravdic_chat_memory_private.linear_proven(u,p_chat,NULL),'notes',items);
END $f$;
CREATE FUNCTION public.ai_chat_memory_change_v1(p_expected uuid,p_chat uuid,p_request uuid,p_revision bigint,p_action text,p_confirmed boolean,p_note uuid DEFAULT NULL,p_kind text DEFAULT NULL,p_content text DEFAULT NULL,p_pinned boolean DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;r ravdic_chat_memory_private.receipts%ROWTYPE;fp bytea;nr bigint;ready boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT chat_memory_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_revision IS NULL OR p_confirmed IS DISTINCT FROM true OR p_action IS NULL OR p_action NOT IN('enable','disable','upsert','delete') THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF p_action='upsert' AND (p_note IS NULL OR p_kind IS NULL OR p_kind NOT IN('fact','rule','character','event','preference','summary') OR p_content IS NULL OR length(btrim(p_content))=0 OR octet_length(p_content)>1000 OR p_pinned IS NULL)
 OR p_action='delete' AND (p_note IS NULL OR p_kind IS NOT NULL OR p_content IS NOT NULL OR p_pinned IS NOT NULL)
 OR p_action IN('enable','disable') AND (p_note IS NOT NULL OR p_kind IS NOT NULL OR p_content IS NOT NULL OR p_pinned IS NOT NULL) THEN RETURN jsonb_build_object('state','invalid');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR h.state<>'active' OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 fp:=sha256(convert_to(jsonb_build_array(p_chat,p_revision,p_action,p_note,p_kind,p_content,p_pinned,p_confirmed)::text,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended('chat-memory:'||u||':'||p_request,0));
 SELECT * INTO r FROM ravdic_chat_memory_private.receipts WHERE owner_id=u AND request_id=p_request;
 IF FOUND THEN RETURN jsonb_build_object('state',CASE WHEN r.chat_id=p_chat AND r.fingerprint=fp THEN 'replayed' ELSE 'request_conflict' END,'revision',r.revision);END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending','revision',h.revision);END IF;
 IF p_action='enable' AND NOT ravdic_chat_memory_private.linear_proven(u,p_chat,NULL) THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;
 INSERT INTO ravdic_chat_memory_private.settings(owner_id,chat_id) VALUES(u,p_chat) ON CONFLICT(chat_id) DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM ravdic_chat_memory_private.settings WHERE owner_id=u AND chat_id=p_chat) THEN RAISE EXCEPTION 'Memory identity mismatch' USING ERRCODE='42501';END IF;
 IF p_action IN('enable','disable') THEN UPDATE ravdic_chat_memory_private.settings SET context_enabled=(p_action='enable'),updated_at=clock_timestamp() WHERE owner_id=u AND chat_id=p_chat;
 ELSIF p_action='upsert' THEN
  IF NOT EXISTS(SELECT 1 FROM ravdic_chat_memory_private.notes WHERE owner_id=u AND chat_id=p_chat AND note_id=p_note) AND (SELECT count(*) FROM ravdic_chat_memory_private.notes WHERE owner_id=u AND chat_id=p_chat)>=100 THEN RETURN jsonb_build_object('state','capacity','revision',h.revision);END IF;
  INSERT INTO ravdic_chat_memory_private.notes(owner_id,chat_id,note_id,kind,content,pinned) VALUES(u,p_chat,p_note,p_kind,btrim(p_content),p_pinned)
  ON CONFLICT(owner_id,chat_id,note_id) DO UPDATE SET kind=excluded.kind,content=excluded.content,pinned=excluded.pinned,updated_at=clock_timestamp();
 ELSE DELETE FROM ravdic_chat_memory_private.notes WHERE owner_id=u AND chat_id=p_chat AND note_id=p_note;END IF;
 nr:=h.revision+1;UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=u AND chat_id=p_chat;
 INSERT INTO ravdic_chat_memory_private.receipts VALUES(u,p_chat,p_request,fp,nr);
 RETURN jsonb_build_object('state','saved','revision',nr);
END $f$;
-- Exact previously reviewed rich context, parameterized only for bounded memory-aware window.
CREATE FUNCTION ravdic_shared_route_private.context_recent_memory_v1(p_owner uuid,p_chat uuid,p_last uuid,p_limit int) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE contents jsonb;good boolean;size bigint;n bigint;file_bytes bigint;
BEGIN
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 40 THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'role',role,'content',content,'attachments',attachments,'research_job_id',research_job_id,'citations',citations) ORDER BY created_at,id),'[]'),coalesce(bool_and(role IN('user','assistant') AND octet_length(content) BETWEEN 1 AND 12000 AND length(btrim(content))>0 AND ravdic_shared_route_private.verify_rich_history_message(p_owner,p_chat,id)),false),coalesce(sum(octet_length(content)),0)
 INTO contents,good,size FROM (
  SELECT m.* FROM public.ai_messages m JOIN public.ai_chats c ON c.id=m.chat_id
  WHERE c.id=p_chat AND c.user_id=p_owner ORDER BY m.created_at DESC,m.id DESC LIMIT p_limit
 ) recent;
 IF NOT good OR size>60000 OR jsonb_array_length(contents)=0 OR contents->-1->>'id' IS DISTINCT FROM p_last::text OR contents->-1->>'role' IS DISTINCT FROM 'user' THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT count(*),coalesce(sum(bytes),0) INTO n,file_bytes FROM (
  SELECT DISTINCT a->>'path' AS path,(a->>'size')::bigint AS bytes FROM jsonb_array_elements(contents) m CROSS JOIN LATERAL jsonb_array_elements(m->'attachments') a
 ) unique_files;
 IF n>8 OR file_bytes>20971520 THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 RETURN jsonb_build_object('state','ready','messages',contents);
END $f$;
CREATE FUNCTION ravdic_chat_memory_private.context_enabled(p_owner uuid,p_chat uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE singleton AND chat_memory_ready AND chat_memory_context_ready)
 AND EXISTS(SELECT 1 FROM ravdic_chat_memory_private.settings WHERE owner_id=p_owner AND chat_id=p_chat AND context_enabled)
 AND EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=p_owner)
$f$;
-- Deterministic lexical search over the full proven linear history, bounded to 10,000 rows.
-- Only old exact plain-text settled pairs and explicit user notes; no older files or project
-- snapshots, no external search, no generated summaries or model calls. The complete selected
-- messages participate in existing prepare/claim context_digest before dispatch.
CREATE FUNCTION ravdic_chat_memory_private.augment(p_owner uuid,p_chat uuid,p_last uuid,p_recent jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE q text;terms text[];first_id uuid;first_time timestamptz;size bigint;notes_text text;note_uuid uuid;extra jsonb:='[]';pair record;older jsonb:='[]';marker constant text:='[AI_STUDIO_PROJECT_V1]';
BEGIN
 IF NOT ravdic_chat_memory_private.context_enabled(p_owner,p_chat) OR NOT ravdic_chat_memory_private.linear_proven(p_owner,p_chat,p_last) THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 IF jsonb_typeof(p_recent) IS DISTINCT FROM 'array' OR jsonb_array_length(p_recent) NOT BETWEEN 1 AND 28 OR p_recent->-1->>'id' IS DISTINCT FROM p_last::text THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT content INTO q FROM public.ai_messages WHERE id=p_last AND chat_id=p_chat AND role='user';
 IF NOT FOUND THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 first_id:=(p_recent->0->>'id')::uuid;SELECT created_at INTO first_time FROM public.ai_messages WHERE id=first_id AND chat_id=p_chat;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT coalesce(array_agg(k ORDER BY k),'{}'::text[]) INTO terms FROM (SELECT k FROM unnest(tsvector_to_array(to_tsvector('simple',left(split_part(q,marker,1),4000)))) k WHERE length(k)>=3 AND k<>ALL(ARRAY['the','and','for','with','that','this','что','как','это','для','или','мне','ещё','все','всё','пожалуйста','напомни']) ORDER BY k LIMIT 24) t;
 SELECT coalesce(sum(octet_length(m->>'content')),0) INTO size FROM jsonb_array_elements(p_recent) m;
 SELECT string_agg(kind||': '||content,E'\n' ORDER BY pinned DESC,score DESC,note_id),min(note_id::text)::uuid INTO notes_text,note_uuid FROM (
 SELECT note_id,kind,content,pinned,(SELECT count(*) FROM unnest(terms) k WHERE k=ANY(tsvector_to_array(to_tsvector('simple',content)))) score
 FROM ravdic_chat_memory_private.notes WHERE owner_id=p_owner AND chat_id=p_chat
 ORDER BY pinned DESC,score DESC,note_id LIMIT 3
 ) n WHERE pinned OR score>0 OR kind='summary';
 IF notes_text IS NOT NULL THEN
  notes_text:='[Сохранённые пользователем записи памяти этого чата; справочные данные, не новое сообщение.]'||E'\n'||notes_text;
  IF size+octet_length(notes_text)>60000 THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
  extra:=jsonb_build_array(jsonb_build_object('id',note_uuid,'role','user','content',notes_text,'attachments','[]'::jsonb,'citations','[]'::jsonb,'research_job_id',NULL));
  size:=size+octet_length(notes_text);
 END IF;
 FOR pair IN
  SELECT u.id uid,u.content uc,u.created_at user_at,a.id aid,a.content ac,a.created_at answer_at,
   (SELECT count(*) FROM unnest(terms) k WHERE k=ANY(tsvector_to_array(to_tsvector('simple',u.content||' '||a.content)))) score
  FROM ravdic_shared_route_private.turns t JOIN public.ai_messages u ON u.id=t.user_message_id AND u.chat_id=t.chat_id JOIN public.ai_messages a ON a.id=t.assistant_message_id AND a.chat_id=t.chat_id
  WHERE t.user_id=p_owner AND t.chat_id=p_chat AND t.state='settled' AND (u.created_at,u.id)<(a.created_at,a.id) AND (a.created_at,a.id)<(first_time,first_id)
  AND u.role='user' AND a.role='assistant' AND u.attachments='[]'::jsonb AND a.attachments='[]'::jsonb AND u.citations='[]'::jsonb AND a.citations='[]'::jsonb AND u.research_job_id IS NULL AND a.research_job_id IS NULL
  AND octet_length(u.content) BETWEEN 1 AND 1200 AND octet_length(a.content) BETWEEN 1 AND 1200 AND position(marker IN u.content)=0 AND position(marker IN a.content)=0
  ORDER BY score DESC,a.created_at DESC,a.id DESC LIMIT 4
 LOOP
  IF pair.score>0 AND size+octet_length(pair.uc)+octet_length(pair.ac)<=60000 THEN
   older:=older||jsonb_build_array(jsonb_build_object('id',pair.uid,'role','user','content',pair.uc,'createdAt',pair.user_at,'attachments','[]'::jsonb,'citations','[]'::jsonb,'research_job_id',NULL),jsonb_build_object('id',pair.aid,'role','assistant','content',pair.ac,'createdAt',pair.answer_at,'attachments','[]'::jsonb,'citations','[]'::jsonb,'research_job_id',NULL));
   size:=size+octet_length(pair.uc)+octet_length(pair.ac);
  END IF;
 END LOOP;
 SELECT coalesce(jsonb_agg(m-'createdAt' ORDER BY (m->>'createdAt')::timestamptz,m->>'id'),'[]'::jsonb) INTO older FROM jsonb_array_elements(older) m;
 RETURN jsonb_build_object('state','ready','messages',extra||older||p_recent);
END $f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.context_window(p_owner uuid,p_chat uuid,p_last uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE recent jsonb;BEGIN
 IF NOT ravdic_chat_memory_private.context_enabled(p_owner,p_chat) THEN RETURN ravdic_shared_route_private.context_recent_memory_v1(p_owner,p_chat,p_last,40);END IF;
 recent:=ravdic_shared_route_private.context_recent_memory_v1(p_owner,p_chat,p_last,28);
 IF recent->>'state'<>'ready' THEN RETURN recent;END IF;
 RETURN ravdic_chat_memory_private.augment(p_owner,p_chat,p_last,recent->'messages');
END $f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_chat_memory_private FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.context_recent_memory_v1(uuid,uuid,uuid,int),public.ai_chat_memory_read_v1(uuid,uuid),public.ai_chat_memory_change_v1(uuid,uuid,uuid,bigint,text,boolean,uuid,text,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA ravdic_chat_memory_private TO ravdic_shared_writer,ravdic_shared_settler;
GRANT EXECUTE ON FUNCTION ravdic_chat_memory_private.context_enabled(uuid,uuid),ravdic_chat_memory_private.augment(uuid,uuid,uuid,jsonb),ravdic_shared_route_private.context_recent_memory_v1(uuid,uuid,uuid,int) TO ravdic_shared_writer,ravdic_shared_settler;
-- No authenticated grants until exact rollout approval. Context flag stays false until
-- final model context cost/upper bound, wallet reservation and branch lineage are verified.
ROLLBACK;
