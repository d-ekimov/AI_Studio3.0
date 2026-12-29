-- Native Multi private participant notes on existing canonical memory records.
-- Managed notes are ALWAYS active=false in the legacy table. Only exact scoped
-- context RPC sees enabled metadata, so old dispatch cannot opt into new notes.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN multi_memory_editor_ready boolean NOT NULL DEFAULT false,ADD COLUMN multi_memory_context_ready boolean NOT NULL DEFAULT false;
CREATE SCHEMA ravdic_multi_memory_editor_private;
REVOKE ALL ON SCHEMA ravdic_multi_memory_editor_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ravdic_multi_memory_editor_private.heads(
 owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 PRIMARY KEY(owner_id,chat_id,branch_id),FOREIGN KEY(branch_id,chat_id,owner_id) REFERENCES public.multi_memory_branches(id,chat_id,user_id) ON DELETE CASCADE
);
CREATE TABLE ravdic_multi_memory_editor_private.record_meta(
 memory_id uuid PRIMARY KEY,owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,kind text NOT NULL CHECK(kind IN('fact','rule','character','event','preference','summary')),enabled boolean NOT NULL DEFAULT false,updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(memory_id,branch_id,chat_id,owner_id) REFERENCES public.multi_memory_records(id,branch_id,chat_id,user_id) ON DELETE CASCADE
);
CREATE TABLE ravdic_multi_memory_editor_private.receipts(
 owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,request_id uuid NOT NULL,fingerprint bytea NOT NULL,revision bigint NOT NULL,
 PRIMARY KEY(owner_id,request_id),FOREIGN KEY(branch_id,chat_id,owner_id) REFERENCES public.multi_memory_branches(id,chat_id,user_id) ON DELETE CASCADE
);
CREATE TABLE ravdic_multi_memory_editor_private.round_epoch(
 round_id uuid PRIMARY KEY REFERENCES public.multi_rounds(id) ON DELETE CASCADE,owner_id uuid NOT NULL,chat_id uuid NOT NULL,branch_id uuid NOT NULL,revision bigint NOT NULL,records_digest bytea NOT NULL CHECK(octet_length(records_digest)=32),
 FOREIGN KEY(branch_id,chat_id,owner_id) REFERENCES public.multi_memory_branches(id,chat_id,user_id) ON DELETE CASCADE
);
ALTER TABLE ravdic_multi_memory_editor_private.heads ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_multi_memory_editor_private.record_meta ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_multi_memory_editor_private.receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_multi_memory_editor_private.round_epoch ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_multi_memory_editor_private FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_multi_memory_editor_private.records_digest(p_owner uuid,p_chat uuid,p_branch uuid) RETURNS bytea
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE n int;body jsonb;BEGIN
 SELECT count(*) INTO n FROM public.multi_memory_records WHERE user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
 IF n>1000 THEN RETURN NULL;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_array(m.id,m.participant_id,m.visibility,m.content,m.pinned,m.active,meta.kind,meta.enabled,
 (SELECT coalesce(jsonb_agg(s.message_id ORDER BY s.message_id),'[]') FROM public.multi_memory_sources s WHERE s.memory_id=m.id AND s.branch_id=m.branch_id AND s.chat_id=m.chat_id AND s.user_id=m.user_id)) ORDER BY m.id),'[]') INTO body
 FROM public.multi_memory_records m LEFT JOIN ravdic_multi_memory_editor_private.record_meta meta ON (meta.memory_id,meta.owner_id,meta.chat_id,meta.branch_id)=(m.id,m.user_id,m.chat_id,m.branch_id)
 WHERE m.user_id=p_owner AND m.chat_id=p_chat AND m.branch_id=p_branch;
 IF octet_length(body::text)>4000000 THEN RETURN NULL;END IF;
 RETURN sha256(convert_to(body::text,'UTF8'));
END $f$;
CREATE FUNCTION ravdic_multi_memory_editor_private.round_snapshot() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE ready boolean;rev bigint;d bytea;BEGIN
 SELECT multi_memory_context_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN NEW;END IF;
 -- Native create already takes these same owner/chat locks; retain exact order.
 PERFORM pg_advisory_xact_lock(hashtextextended(NEW.user_id::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(NEW.chat_id::text,41));
 SELECT coalesce((SELECT revision FROM ravdic_multi_memory_editor_private.heads WHERE owner_id=NEW.user_id AND chat_id=NEW.chat_id AND branch_id=NEW.branch_id),0) INTO rev;
 d:=ravdic_multi_memory_editor_private.records_digest(NEW.user_id,NEW.chat_id,NEW.branch_id);
 IF d IS NULL THEN RAISE EXCEPTION 'native memory snapshot capacity' USING ERRCODE='42501';END IF;
 INSERT INTO ravdic_multi_memory_editor_private.round_epoch VALUES(NEW.id,NEW.user_id,NEW.chat_id,NEW.branch_id,rev,d);
 RETURN NEW;
END $f$;
CREATE TRIGGER ravdic_multi_memory_round_epoch AFTER INSERT ON public.multi_rounds FOR EACH ROW EXECUTE FUNCTION ravdic_multi_memory_editor_private.round_snapshot();

CREATE FUNCTION public.multi_041_memory_editor_read_v3(p_expected uuid,p_chat uuid,p_branch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;ctx boolean;r public.multi_rounds%ROWTYPE;rev bigint;items jsonb;participants jsonb;busy boolean;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT multi_memory_editor_ready,multi_memory_context_ready INTO ready,ctx FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_branches b JOIN public.multi_memory_chats c ON c.id=b.chat_id AND c.user_id=b.user_id WHERE (b.user_id,b.chat_id,b.id)=(u,p_chat,p_branch)) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO r FROM public.multi_rounds WHERE user_id=u AND chat_id=p_chat AND branch_id=p_branch ORDER BY updated_at DESC,id DESC LIMIT 1;
 IF NOT FOUND OR jsonb_typeof(r.plan->'participants') IS DISTINCT FROM 'array' OR jsonb_array_length(r.plan->'participants') NOT BETWEEN 2 AND 15 THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(r.plan->'participants') p WHERE jsonb_typeof(p->'modelId') IS DISTINCT FROM 'string' OR length(p->>'modelId') NOT BETWEEN 1 AND 120 OR jsonb_typeof(p->'name') IS DISTINCT FROM 'string' OR length(p->>'name')>80)
 OR (SELECT count(DISTINCT p->>'modelId') FROM jsonb_array_elements(r.plan->'participants') p)<>jsonb_array_length(r.plan->'participants') THEN RETURN jsonb_build_object('state','integrity_conflict');END IF;
 SELECT jsonb_agg(jsonb_build_object('id',p->>'modelId','name',p->>'name') ORDER BY ord) INTO participants FROM jsonb_array_elements(r.plan->'participants') WITH ORDINALITY AS x(p,ord);
 SELECT coalesce((SELECT revision FROM ravdic_multi_memory_editor_private.heads WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch),0) INTO rev;
 SELECT EXISTS(SELECT 1 FROM public.multi_rounds WHERE user_id=u AND chat_id=p_chat AND status IN('ready','claimed','settlement_unknown')) INTO busy;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',m.id,'participantId',m.participant_id,'visibility',m.visibility,'kind',meta.kind,'content',m.content,'pinned',m.pinned,'enabled',meta.enabled,'updatedAt',meta.updated_at) ORDER BY m.pinned DESC,m.created_at,m.id),'[]') INTO items
 FROM public.multi_memory_records m JOIN ravdic_multi_memory_editor_private.record_meta meta ON (meta.memory_id,meta.owner_id,meta.chat_id,meta.branch_id)=(m.id,m.user_id,m.chat_id,m.branch_id) WHERE m.user_id=u AND m.chat_id=p_chat AND m.branch_id=p_branch AND NOT m.active;
 RETURN jsonb_build_object('state','ok','chatId',p_chat,'branchId',p_branch,'roundId',r.id,'revision',rev,'contextReady',ctx,'roundPending',busy,'participants',participants,'notes',items);
END $f$;
CREATE FUNCTION public.multi_041_memory_editor_change_v3(p_expected uuid,p_chat uuid,p_branch uuid,p_round uuid,p_request uuid,p_revision bigint,p_action text,p_confirmed boolean,p_note uuid,p_visibility text DEFAULT NULL,p_participant text DEFAULT NULL,p_kind text DEFAULT NULL,p_content text DEFAULT NULL,p_pinned boolean DEFAULT NULL,p_enabled boolean DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;ctx boolean;r public.multi_rounds%ROWTYPE;rev bigint;receipt ravdic_multi_memory_editor_private.receipts%ROWTYPE;m public.multi_memory_records%ROWTYPE;fp bytea;BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT multi_memory_editor_ready,multi_memory_context_ready INTO ready,ctx FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_chat IS NULL OR p_branch IS NULL OR p_round IS NULL OR p_request IS NULL OR p_revision IS NULL OR p_revision<0 OR p_action IS NULL OR p_action NOT IN('upsert','delete') OR p_confirmed IS DISTINCT FROM true OR p_note IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF p_action='upsert' AND (p_visibility IS NULL OR p_visibility NOT IN('private','shared') OR p_visibility='private' AND p_participant IS NULL OR p_visibility='shared' AND p_participant IS NOT NULL OR p_kind IS NULL OR p_kind NOT IN('fact','rule','character','event','preference','summary') OR p_content IS NULL OR length(btrim(p_content))=0 OR octet_length(p_content)>1000 OR p_pinned IS NULL OR p_enabled IS NULL)
 OR p_action='delete' AND (p_visibility IS NOT NULL OR p_participant IS NOT NULL OR p_kind IS NOT NULL OR p_content IS NOT NULL OR p_pinned IS NOT NULL OR p_enabled IS NOT NULL) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF p_enabled IS TRUE AND NOT ctx THEN RETURN jsonb_build_object('state','context_unavailable');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 IF NOT EXISTS(SELECT 1 FROM public.multi_memory_branches b JOIN public.multi_memory_chats c ON c.id=b.chat_id AND c.user_id=b.user_id WHERE (b.user_id,b.chat_id,b.id)=(u,p_chat,p_branch)) THEN RETURN jsonb_build_object('state','not_found');END IF;
 fp:=sha256(convert_to(jsonb_build_array(p_chat,p_branch,p_round,p_revision,p_action,p_note,p_visibility,p_participant,p_kind,p_content,p_pinned,p_enabled)::text,'UTF8'));
 SELECT * INTO receipt FROM ravdic_multi_memory_editor_private.receipts WHERE owner_id=u AND request_id=p_request;
 IF FOUND THEN IF receipt.chat_id<>p_chat OR receipt.branch_id<>p_branch OR receipt.fingerprint<>fp THEN RETURN jsonb_build_object('state','request_conflict');END IF;RETURN jsonb_build_object('state','replayed','revision',receipt.revision);END IF;
 SELECT * INTO r FROM public.multi_rounds WHERE user_id=u AND chat_id=p_chat AND branch_id=p_branch ORDER BY updated_at DESC,id DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce((SELECT revision FROM ravdic_multi_memory_editor_private.heads WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch),0) INTO rev;
 IF p_round<>r.id OR rev<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',rev);END IF;
 IF EXISTS(SELECT 1 FROM public.multi_rounds WHERE user_id=u AND chat_id=p_chat AND status IN('ready','claimed','settlement_unknown')) THEN RETURN jsonb_build_object('state','round_pending','revision',rev);END IF;
 IF p_action='upsert' AND p_visibility='private' AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r.plan->'participants') p WHERE p->>'modelId'=p_participant) THEN RETURN jsonb_build_object('state','participant_unavailable','revision',rev);END IF;
 SELECT * INTO m FROM public.multi_memory_records WHERE id=p_note AND user_id=u AND chat_id=p_chat AND branch_id=p_branch;
 IF FOUND THEN
  IF m.active OR NOT EXISTS(SELECT 1 FROM ravdic_multi_memory_editor_private.record_meta WHERE memory_id=p_note AND owner_id=u AND chat_id=p_chat AND branch_id=p_branch) THEN RETURN jsonb_build_object('state','not_found');END IF;
  IF p_action='upsert' AND (m.visibility IS DISTINCT FROM p_visibility OR m.participant_id IS DISTINCT FROM p_participant) THEN RETURN jsonb_build_object('state','scope_conflict','revision',rev);END IF;
 ELSE
  IF p_action='delete' THEN RETURN jsonb_build_object('state','not_found');END IF;
  IF EXISTS(SELECT 1 FROM public.multi_memory_records WHERE id=p_note) THEN RETURN jsonb_build_object('state','request_conflict');END IF;
  IF (SELECT count(*) FROM ravdic_multi_memory_editor_private.record_meta WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch)>=100 THEN RETURN jsonb_build_object('state','capacity','revision',rev);END IF;
 END IF;
 INSERT INTO ravdic_multi_memory_editor_private.heads(owner_id,chat_id,branch_id) VALUES(u,p_chat,p_branch) ON CONFLICT DO NOTHING;
 IF p_action='delete' THEN DELETE FROM public.multi_memory_records WHERE id=p_note AND user_id=u AND chat_id=p_chat AND branch_id=p_branch;
 ELSE
  INSERT INTO public.multi_memory_records(id,branch_id,chat_id,user_id,participant_id,visibility,content,pinned,active) VALUES(p_note,p_branch,p_chat,u,p_participant,p_visibility,btrim(p_content),p_pinned,false)
  ON CONFLICT(id) DO UPDATE SET content=excluded.content,pinned=excluded.pinned WHERE multi_memory_records.user_id=u AND multi_memory_records.chat_id=p_chat AND multi_memory_records.branch_id=p_branch AND NOT multi_memory_records.active;
  INSERT INTO ravdic_multi_memory_editor_private.record_meta VALUES(p_note,u,p_chat,p_branch,p_kind,p_enabled,clock_timestamp()) ON CONFLICT(memory_id) DO UPDATE SET kind=excluded.kind,enabled=excluded.enabled,updated_at=clock_timestamp() WHERE record_meta.owner_id=u AND record_meta.chat_id=p_chat AND record_meta.branch_id=p_branch;
 END IF;
 rev:=rev+1;UPDATE ravdic_multi_memory_editor_private.heads SET revision=rev WHERE owner_id=u AND chat_id=p_chat AND branch_id=p_branch;
 INSERT INTO ravdic_multi_memory_editor_private.receipts VALUES(u,p_chat,p_branch,p_request,fp,rev);
 RETURN jsonb_build_object('state','saved','revision',rev);
END $f$;

CREATE FUNCTION public.multi_041_memory_context_v3(p_owner uuid,p_session uuid,p_aal text,p_chat uuid,p_branch uuid,p_round uuid,p_attempt uuid,p_participant text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r public.multi_rounds%ROWTYPE;at public.multi_041_attempts%ROWTYPE;e ravdic_multi_memory_editor_private.round_epoch%ROWTYPE;ready boolean;rev bigint;query text;terms text[];same_round_cut bigint;independent boolean;share boolean;items jsonb;arch jsonb;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT multi_memory_context_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 SELECT * INTO r FROM public.multi_rounds WHERE id=p_round AND user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND status='claimed' AND attempt_id=p_attempt;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO at FROM public.multi_041_attempts WHERE id=p_attempt AND round_id=p_round AND model_id=p_participant AND status='preparing' AND step_index=r.step_cursor;
 IF NOT FOUND OR r.plan->'participants'->r.step_cursor->>'modelId' IS DISTINCT FROM p_participant THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO e FROM ravdic_multi_memory_editor_private.round_epoch WHERE round_id=p_round AND owner_id=p_owner AND chat_id=p_chat AND branch_id=p_branch;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 SELECT coalesce((SELECT revision FROM ravdic_multi_memory_editor_private.heads WHERE owner_id=p_owner AND chat_id=p_chat AND branch_id=p_branch),0) INTO rev;
 IF rev<>e.revision OR ravdic_multi_memory_editor_private.records_digest(p_owner,p_chat,p_branch) IS DISTINCT FROM e.records_digest THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 IF jsonb_typeof(r.previous) IS DISTINCT FROM 'array' OR jsonb_typeof(r.replies) IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 SELECT min(sequence_no) INTO same_round_cut FROM public.multi_memory_messages WHERE user_id=p_owner AND chat_id=p_chat AND branch_id=p_branch AND round_id=p_round AND role='user';
 IF same_round_cut IS NULL THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 independent:=coalesce(r.plan->>'discussionMode','sequential')='independent';share:=coalesce(r.plan->>'sharePreviousRounds','true')='true';
 query:=r.plan->>'prompt';IF NOT independent THEN SELECT query||E'\n'||coalesce(string_agg(x->>'text',E'\n'),'') INTO query FROM jsonb_array_elements(r.replies) x;END IF;
 SELECT coalesce(array_agg(k ORDER BY k),'{}'::text[]) INTO terms FROM (SELECT k FROM unnest(tsvector_to_array(to_tsvector('simple',left(query,12000)))) k WHERE length(k)>=3 AND k<>ALL(ARRAY['the','and','for','with','that','this','что','как','это','для','или','все','всё']) ORDER BY k LIMIT 32) t;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'chatId',p_chat,'branchId',p_branch,'participantId',participant_id,'visibility',visibility,'text',text_value,'pinned',pinned,'active',true,'sourceMessageIds',sources) ORDER BY pinned DESC,score DESC,id),'[]') INTO items FROM (
  SELECT x.*,(SELECT count(*) FROM unnest(terms) k WHERE k=ANY(tsvector_to_array(to_tsvector('simple',x.text_value)))) score FROM (
   SELECT m.id,m.participant_id,m.visibility,CASE WHEN meta.kind IS NULL THEN m.content ELSE meta.kind||': '||m.content END text_value,m.pinned,
    (SELECT coalesce(jsonb_agg(s.message_id ORDER BY s.message_id),'[]') FROM public.multi_memory_sources s WHERE (s.memory_id,s.user_id,s.chat_id,s.branch_id)=(m.id,p_owner,p_chat,p_branch)) sources
   FROM public.multi_memory_records m LEFT JOIN ravdic_multi_memory_editor_private.record_meta meta ON (meta.memory_id,meta.owner_id,meta.chat_id,meta.branch_id)=(m.id,m.user_id,m.chat_id,m.branch_id)
   WHERE (m.user_id,m.chat_id,m.branch_id)=(p_owner,p_chat,p_branch) AND ((meta.memory_id IS NULL AND m.active) OR (meta.memory_id IS NOT NULL AND NOT m.active AND meta.enabled)) AND (m.visibility='private' AND m.participant_id=p_participant OR m.visibility='shared' AND share)
  ) x WHERE x.visibility='private' OR NOT independent OR jsonb_array_length(x.sources)>0 AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements_text(x.sources) AS src(value) WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r.previous) p WHERE p->>'id'=src.value))
  ORDER BY pinned DESC,score DESC,id LIMIT 200
 ) ranked WHERE ranked.pinned OR ranked.score>0;
 SELECT CASE WHEN share THEN coalesce(jsonb_agg(jsonb_build_object('id','archive:'||id::text,'chatId',p_chat,'branchId',p_branch,'participantId',NULL,'visibility','shared','text',text_value,'pinned',false,'active',true,'sourceMessageIds',jsonb_build_array(id)) ORDER BY score DESC,sequence_no DESC),'[]') ELSE '[]' END INTO arch FROM (
  SELECT m.id,m.sequence_no,(CASE WHEN m.role='user' THEN 'User' ELSE coalesce(m.participant_id,'Assistant') END)||': '||left(m.content,4000) text_value,(SELECT count(*) FROM unnest(terms) k WHERE k=ANY(tsvector_to_array(to_tsvector('simple',left(m.content,12000))))) score
  FROM public.multi_memory_messages m WHERE (m.user_id,m.chat_id,m.branch_id)=(p_owner,p_chat,p_branch) AND m.sequence_no<same_round_cut AND m.round_id IS DISTINCT FROM p_round AND (NOT independent OR EXISTS(SELECT 1 FROM jsonb_array_elements(r.previous) p WHERE p->>'id'=m.id::text))
  ORDER BY score DESC,m.sequence_no DESC LIMIT 50
 ) ranked WHERE share AND ranked.score>0;
 IF octet_length((items||arch)::text)>2000000 THEN RETURN jsonb_build_object('state','context_conflict');END IF;
 RETURN jsonb_build_object('state','ok','ownerId',p_owner,'chatId',p_chat,'branchId',p_branch,'roundId',p_round,'attemptId',p_attempt,'participantId',p_participant,'revision',rev,'records',items||arch);
END $f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ravdic_multi_memory_editor_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.multi_041_memory_editor_read_v3(uuid,uuid,uuid),public.multi_041_memory_editor_change_v3(uuid,uuid,uuid,uuid,uuid,bigint,text,boolean,uuid,text,text,text,text,boolean,boolean),public.multi_041_memory_context_v3(uuid,uuid,text,uuid,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
-- Future exact grants and verified budget adapter, no hidden summarization/provider.
ROLLBACK;
