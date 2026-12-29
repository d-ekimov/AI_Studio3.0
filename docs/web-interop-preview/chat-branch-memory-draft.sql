-- Branch-local memory and explicit user system instructions, default-disabled, no provider.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN branch_prompt_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_chat_branch_private.memory_settings(
 owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,configured boolean NOT NULL DEFAULT false,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(owner_id,chat_id,branch_id),FOREIGN KEY(owner_id,chat_id,branch_id) REFERENCES ravdic_chat_branch_private.branches(owner_id,chat_id,branch_id) ON DELETE CASCADE,
 CHECK(configured OR NOT enabled)
);
CREATE TABLE ravdic_chat_branch_private.memory_notes(
 owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,note_id uuid NOT NULL,kind text NOT NULL CHECK(kind IN('fact','rule','character','event','preference','summary')),content text NOT NULL CHECK(length(btrim(content))>0 AND octet_length(content)<=1000),pinned boolean NOT NULL DEFAULT false,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(owner_id,chat_id,branch_id,note_id),FOREIGN KEY(owner_id,chat_id,branch_id) REFERENCES ravdic_chat_branch_private.memory_settings(owner_id,chat_id,branch_id) ON DELETE CASCADE
);
CREATE TABLE ravdic_chat_branch_private.memory_receipts(owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,request_id uuid NOT NULL,fingerprint bytea NOT NULL,revision bigint NOT NULL,PRIMARY KEY(owner_id,request_id),FOREIGN KEY(owner_id,chat_id,branch_id) REFERENCES ravdic_chat_branch_private.memory_settings(owner_id,chat_id,branch_id) ON DELETE CASCADE);
ALTER TABLE ravdic_chat_branch_private.memory_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_chat_branch_private.memory_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_chat_branch_private.memory_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_chat_branch_private.memory_settings,ravdic_chat_branch_private.memory_notes,ravdic_chat_branch_private.memory_receipts FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;

CREATE FUNCTION public.ai_chat_branch_memory_read_v1(p_expected uuid,p_chat uuid,p_branch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;ready boolean;ctx boolean;s ravdic_chat_branch_private.memory_settings%ROWTYPE;items jsonb;prior boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT chat_branch_ready,branch_prompt_ready INTO ready,ctx FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat AND state='active';
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) OR NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.branches WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO s FROM ravdic_chat_branch_private.memory_settings WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch;
 SELECT EXISTS(SELECT 1 FROM ravdic_chat_memory_private.settings WHERE owner_id=u AND chat_id=p_chat AND context_enabled) INTO prior;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',note_id,'kind',kind,'content',content,'pinned',pinned,'createdAt',created_at,'updatedAt',updated_at) ORDER BY pinned DESC,created_at,note_id),'[]') INTO items FROM ravdic_chat_branch_private.memory_notes WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch;
 RETURN jsonb_build_object('state','ok','revision',h.revision,'branchId',p_branch,'configured',coalesce(s.configured,false),'enabled',coalesce(s.enabled,false),'previousChatMemoryEnabled',prior,'contextReady',ctx,'notes',items);
END $f$;
CREATE FUNCTION public.ai_chat_branch_memory_change_v1(p_expected uuid,p_chat uuid,p_branch uuid,p_request uuid,p_revision bigint,p_action text,p_confirmed boolean,p_note uuid DEFAULT NULL,p_kind text DEFAULT NULL,p_content text DEFAULT NULL,p_pinned boolean DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;r ravdic_chat_branch_private.memory_receipts%ROWTYPE;fp bytea;nr bigint;ready boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT chat_branch_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_chat IS NULL OR p_branch IS NULL OR p_request IS NULL OR p_revision IS NULL OR p_confirmed IS DISTINCT FROM true OR p_action IS NULL OR p_action NOT IN('enable','disable','upsert','delete') THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF p_action='upsert' AND (p_note IS NULL OR p_kind IS NULL OR p_kind NOT IN('fact','rule','character','event','preference','summary') OR p_content IS NULL OR length(btrim(p_content))=0 OR octet_length(p_content)>1000 OR p_pinned IS NULL)
 OR p_action='delete' AND (p_note IS NULL OR p_kind IS NOT NULL OR p_content IS NOT NULL OR p_pinned IS NOT NULL)
 OR p_action IN('enable','disable') AND (p_note IS NOT NULL OR p_kind IS NOT NULL OR p_content IS NOT NULL OR p_pinned IS NOT NULL) THEN RETURN jsonb_build_object('state','invalid');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR h.state<>'active' OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) OR NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.branches WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch) THEN RETURN jsonb_build_object('state','not_found');END IF;
 fp:=sha256(convert_to(jsonb_build_array(p_chat,p_branch,p_revision,p_action,p_note,p_kind,p_content,p_pinned)::text,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended('branch-memory:'||u||':'||p_request,0));
 SELECT * INTO r FROM ravdic_chat_branch_private.memory_receipts WHERE owner_id=u AND request_id=p_request;
 IF FOUND THEN RETURN jsonb_build_object('state',CASE WHEN r.chat_id=p_chat AND r.branch_id=p_branch AND r.fingerprint=fp THEN 'replayed' ELSE 'request_conflict' END,'revision',r.revision);END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending','revision',h.revision);END IF;
 IF p_action='enable' AND NOT ravdic_chat_branch_private.proven(u,p_chat,p_branch) THEN RETURN jsonb_build_object('state','lineage_unverified','revision',h.revision);END IF;
 INSERT INTO ravdic_chat_branch_private.memory_settings(owner_id,chat_id,branch_id) VALUES(u,p_chat,p_branch) ON CONFLICT DO NOTHING;
 IF p_action IN('enable','disable') THEN UPDATE ravdic_chat_branch_private.memory_settings SET configured=true,enabled=(p_action='enable') WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch;
 ELSIF p_action='upsert' THEN
  IF NOT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.memory_notes WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch AND note_id=p_note) AND (SELECT count(*) FROM ravdic_chat_branch_private.memory_notes WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch)>=100 THEN RETURN jsonb_build_object('state','capacity','revision',h.revision);END IF;
  INSERT INTO ravdic_chat_branch_private.memory_notes(owner_id,chat_id,branch_id,note_id,kind,content,pinned) VALUES(u,p_chat,p_branch,p_note,p_kind,btrim(p_content),p_pinned)
  ON CONFLICT(owner_id,chat_id,branch_id,note_id) DO UPDATE SET kind=excluded.kind,content=excluded.content,pinned=excluded.pinned,updated_at=clock_timestamp();
 ELSE DELETE FROM ravdic_chat_branch_private.memory_notes WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch AND note_id=p_note;END IF;
 nr:=h.revision+1;UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=u AND chat_id=p_chat;
 INSERT INTO ravdic_chat_branch_private.memory_receipts VALUES(u,p_chat,p_branch,p_request,fp,nr);
 RETURN jsonb_build_object('state','saved','revision',nr);
END $f$;

-- No implicit import of global chat notes into branches. User makes an explicit
-- branch-local memory choice when the previous linear memory was enabled.
CREATE FUNCTION ravdic_chat_branch_private.prompt_policy(p_owner uuid,p_chat uuid,p_branch uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE ready boolean;old_memory boolean;cfg boolean;mem boolean;instructions text;BEGIN
 SELECT branch_prompt_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton;
 SELECT EXISTS(SELECT 1 FROM ravdic_chat_memory_private.settings WHERE owner_id=p_owner AND chat_id=p_chat AND context_enabled) INTO old_memory;
 SELECT configured,enabled INTO cfg,mem FROM ravdic_chat_branch_private.memory_settings WHERE owner_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
 SELECT system_instructions INTO instructions FROM ravdic_chat_profile_private.profiles WHERE owner_id=p_owner AND chat_id=p_chat;
 instructions:=coalesce(instructions,'');cfg:=coalesce(cfg,false);mem:=coalesce(mem,false);
 IF (old_memory AND NOT cfg) OR (NOT ready AND (old_memory OR mem OR instructions<>'')) THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 RETURN jsonb_build_object('state','ready','memory',mem,'systemInstructions',instructions,'window',CASE WHEN mem OR instructions<>'' THEN 28 ELSE 40 END);
END $f$;
CREATE FUNCTION ravdic_chat_branch_private.augment_branch(p_owner uuid,p_chat uuid,p_branch uuid,p_last uuid,p_recent jsonb,p_policy jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE q text;terms text[];cutoff int;first_id uuid;size bigint;notes_text text;instruction text;note_uuid uuid;system_uuid uuid;system_msg jsonb:='[]';extra jsonb:='[]';older jsonb:='[]';pair record;marker constant text:='[AI_STUDIO_PROJECT_V1]';BEGIN
 IF p_policy->>'state'<>'ready' OR jsonb_typeof(p_recent) IS DISTINCT FROM 'array' OR jsonb_array_length(p_recent) NOT BETWEEN 1 AND 40 OR p_recent->-1->>'id' IS DISTINCT FROM p_last::text THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT coalesce(sum(octet_length(m->>'content')),0) INTO size FROM jsonb_array_elements(p_recent) m;
 instruction:=p_policy->>'systemInstructions';
 IF instruction<>'' THEN
  system_uuid:=md5('ravdic-user-system:'||p_owner||':'||p_chat||':'||p_branch)::uuid;
  IF size+octet_length(instruction)>60000 OR EXISTS(SELECT 1 FROM public.ai_messages WHERE id=system_uuid AND chat_id=p_chat) THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
  system_msg:=jsonb_build_array(jsonb_build_object('id',system_uuid,'role','system','content',instruction,'attachments','[]'::jsonb,'citations','[]'::jsonb,'research_job_id',NULL));size:=size+octet_length(instruction);
 END IF;
 IF p_policy->>'memory'='true' THEN
  SELECT content INTO q FROM public.ai_messages WHERE id=p_last AND chat_id=p_chat AND role='user';
  IF NOT FOUND THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
  first_id:=(p_recent->0->>'id')::uuid;
  SELECT seq_no INTO cutoff FROM ravdic_chat_branch_private.path(p_owner,p_chat,p_branch) WHERE message_id=first_id;
  IF NOT FOUND THEN
   IF first_id<>p_last THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
   SELECT head_length+1 INTO cutoff FROM ravdic_chat_branch_private.branches WHERE owner_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
  END IF;
  SELECT coalesce(array_agg(k ORDER BY k),'{}'::text[]) INTO terms FROM (SELECT k FROM unnest(tsvector_to_array(to_tsvector('simple',left(split_part(q,marker,1),4000)))) k WHERE length(k)>=3 AND k<>ALL(ARRAY['the','and','for','with','that','this','что','как','это','для','или','мне','ещё','все','всё','пожалуйста','напомни']) ORDER BY k LIMIT 24) t;
  SELECT string_agg(kind||': '||content,E'\n' ORDER BY pinned DESC,score DESC,note_id) INTO notes_text FROM (
    SELECT note_id,kind,content,pinned,(SELECT count(*) FROM unnest(terms) k WHERE k=ANY(tsvector_to_array(to_tsvector('simple',content)))) score
    FROM ravdic_chat_branch_private.memory_notes WHERE owner_id=p_owner AND chat_id=p_chat AND branch_id=p_branch ORDER BY pinned DESC,score DESC,note_id LIMIT 3
  ) notes WHERE pinned OR score>0 OR kind='summary';
  IF notes_text IS NOT NULL THEN
   notes_text:='[Записи пользователя только для выбранной ветви; справочные данные.]'||E'\n'||notes_text;
   note_uuid:=md5('ravdic-branch-notes:'||p_owner||':'||p_chat||':'||p_branch)::uuid;
   IF size+octet_length(notes_text)>60000 OR EXISTS(SELECT 1 FROM public.ai_messages WHERE id=note_uuid AND chat_id=p_chat) OR note_uuid=system_uuid THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
   extra:=jsonb_build_array(jsonb_build_object('id',note_uuid,'role','user','content',notes_text,'attachments','[]'::jsonb,'citations','[]'::jsonb,'research_job_id',NULL));size:=size+octet_length(notes_text);
  END IF;
  -- Both messages of the settled pair must be on the selected ancestor path,
  -- and strictly before its recent window. Never scan sibling-private notes or text.
  FOR pair IN
   WITH scope AS MATERIALIZED(SELECT seq_no,message_id FROM ravdic_chat_branch_private.path(p_owner,p_chat,p_branch))
   SELECT u.id uid,u.content uc,up.seq_no us,a.id aid,a.content ac,ap.seq_no ats,(SELECT count(*) FROM unnest(terms) k WHERE k=ANY(tsvector_to_array(to_tsvector('simple',u.content||' '||a.content)))) score
   FROM ravdic_shared_route_private.turns t JOIN scope up ON up.message_id=t.user_message_id JOIN scope ap ON ap.message_id=t.assistant_message_id
   JOIN public.ai_messages u ON u.id=t.user_message_id AND u.chat_id=t.chat_id JOIN public.ai_messages a ON a.id=t.assistant_message_id AND a.chat_id=t.chat_id
   WHERE t.user_id=p_owner AND t.chat_id=p_chat AND t.state='settled' AND up.seq_no<ap.seq_no AND ap.seq_no<cutoff AND u.role='user' AND a.role='assistant'
   AND t.prompt_digest=sha256(convert_to(u.content,'UTF8')) AND t.response_digest=sha256(convert_to(a.content,'UTF8'))
   AND u.attachments='[]'::jsonb AND a.attachments='[]'::jsonb AND u.citations='[]'::jsonb AND a.citations='[]'::jsonb AND u.research_job_id IS NULL AND a.research_job_id IS NULL
   AND octet_length(u.content) BETWEEN 1 AND 1200 AND octet_length(a.content) BETWEEN 1 AND 1200 AND position(marker IN u.content)=0 AND position(marker IN a.content)=0
   ORDER BY score DESC,ap.seq_no DESC LIMIT 4
  LOOP
   IF pair.score>0 AND size+octet_length(pair.uc)+octet_length(pair.ac)<=60000 THEN
    older:=older||jsonb_build_array(jsonb_build_object('id',pair.uid,'role','user','content',pair.uc,'position',pair.us,'attachments','[]'::jsonb,'citations','[]'::jsonb,'research_job_id',NULL),jsonb_build_object('id',pair.aid,'role','assistant','content',pair.ac,'position',pair.ats,'attachments','[]'::jsonb,'citations','[]'::jsonb,'research_job_id',NULL));size:=size+octet_length(pair.uc)+octet_length(pair.ac);
   END IF;
  END LOOP;
  SELECT coalesce(jsonb_agg(m-'position' ORDER BY (m->>'position')::int),'[]') INTO older FROM jsonb_array_elements(older) m;
 END IF;
 IF jsonb_array_length(system_msg||extra||older||p_recent)>40 OR size>60000 THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 RETURN jsonb_build_object('state','ready','messages',system_msg||extra||older||p_recent);
END $f$;
CREATE OR REPLACE FUNCTION ravdic_chat_branch_private.branch_context(p_owner uuid,p_chat uuid,p_last uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_chat_branch_private.bindings%ROWTYPE;op text;n int;in_path boolean;contents jsonb;good boolean;size bigint;fcount int;fbytes bigint;policy jsonb;lim int;BEGIN
 SELECT bind.* INTO b FROM ravdic_chat_branch_private.operation_guard opg JOIN ravdic_chat_branch_private.bindings bind ON bind.owner_id=opg.owner_id AND bind.request_id=opg.request_id WHERE opg.tx=txid_current() AND bind.owner_id=p_owner AND bind.chat_id=p_chat AND bind.user_message_id=p_last AND opg.operation IN('prepare','claim');
 IF NOT FOUND THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT operation INTO op FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current() AND owner_id=b.owner_id AND request_id=b.request_id;
 IF NOT ravdic_chat_branch_private.proven(p_owner,p_chat,b.branch_id) THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 policy:=ravdic_chat_branch_private.prompt_policy(p_owner,p_chat,b.branch_id);IF policy->>'state'<>'ready' THEN RETURN policy;END IF;lim:=(policy->>'window')::int;
 SELECT head_length INTO n FROM ravdic_chat_branch_private.branches WHERE owner_id=p_owner AND chat_id=p_chat AND branch_id=b.branch_id;
 SELECT EXISTS(SELECT 1 FROM ravdic_chat_branch_private.path(p_owner,p_chat,b.branch_id) WHERE seq_no=n AND message_id=p_last) INTO in_path;
 IF op='claim' AND NOT in_path OR op='prepare' AND in_path THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 IF NOT in_path THEN n:=n+1;END IF;
 WITH eligible AS (
  SELECT p.seq_no,p.message_id FROM ravdic_chat_branch_private.path(p_owner,p_chat,b.branch_id) p WHERE p.seq_no>n-lim
  UNION ALL SELECT n,p_last WHERE NOT in_path
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',m.id,'role',m.role,'content',m.content,'attachments',m.attachments,'research_job_id',m.research_job_id,'citations',m.citations) ORDER BY e.seq_no),'[]'),coalesce(bool_and(m.role IN('user','assistant') AND octet_length(m.content) BETWEEN 1 AND 12000 AND length(btrim(m.content))>0 AND ravdic_shared_route_private.verify_rich_history_message(p_owner,p_chat,m.id)),false),coalesce(sum(octet_length(m.content)),0)
 INTO contents,good,size FROM eligible e JOIN public.ai_messages m ON m.id=e.message_id AND m.chat_id=p_chat;
 IF NOT good OR size>60000 OR jsonb_array_length(contents)<>least(n,lim) OR contents->-1->>'id' IS DISTINCT FROM p_last::text OR contents->-1->>'role' IS DISTINCT FROM 'user' THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT count(*),coalesce(sum(bytes),0) INTO fcount,fbytes FROM (SELECT DISTINCT a->>'path' AS path,(a->>'size')::bigint AS bytes FROM jsonb_array_elements(contents) m CROSS JOIN LATERAL jsonb_array_elements(m->'attachments') a) refs;
 IF fcount>8 OR fbytes>20971520 THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 RETURN ravdic_chat_branch_private.augment_branch(p_owner,p_chat,b.branch_id,p_last,contents,policy);
END $f$;
CREATE OR REPLACE FUNCTION public.ai_chat_branch_turn_prepare_v1(p_expected uuid,p_chat uuid,p_branch uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_response_length text) RETURNS jsonb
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
  IF ravdic_chat_branch_private.prompt_policy(u,p_chat,p_branch)->>'state'<>'ready' THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
  INSERT INTO ravdic_chat_branch_private.bindings VALUES(u,p_chat,p_branch,p_request,p_message);
 END IF;
 INSERT INTO ravdic_chat_branch_private.operation_guard VALUES(txid_current(),u,p_request,'prepare');
 r:=public.ai_shared_turn_prepare_v2(u,p_chat,p_request,p_message,p_revision,p_model,p_text,p_response_length);
 DELETE FROM ravdic_chat_branch_private.operation_guard WHERE tx=txid_current();
 IF NOT existing AND r->>'state'<>'prepared' THEN DELETE FROM ravdic_chat_branch_private.bindings WHERE owner_id=u AND request_id=p_request;END IF;
 RETURN r;
END $f$;
REVOKE ALL ON FUNCTION ravdic_chat_branch_private.prompt_policy(uuid,uuid,uuid),ravdic_chat_branch_private.augment_branch(uuid,uuid,uuid,uuid,jsonb,jsonb),public.ai_chat_branch_memory_read_v1(uuid,uuid,uuid),public.ai_chat_branch_memory_change_v1(uuid,uuid,uuid,uuid,bigint,text,boolean,uuid,text,text,boolean) FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
CREATE OR REPLACE FUNCTION public.ai_chat_branch_turn_claim_v1(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_request uuid) RETURNS jsonb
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
 IF r->>'state'='admitted' THEN UPDATE ravdic_chat_branch_private.reserve_proof SET used=true WHERE owner_id=p_owner AND request_id=p_request;r:=r||jsonb_build_object('branchId',p_branch);END IF;
 RETURN r;
END $f$;
-- No authenticated grants, no finance writer, no model dispatch. Exact provider mapping and cost
-- verification must be installed before branch_prompt_ready may be enabled in the real service.
ROLLBACK;
