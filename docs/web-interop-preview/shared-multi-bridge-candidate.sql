-- PRODUCTION-SHAPED DRAFT only. Text-only legacy Multi bridge; no copied messages, no live mapping.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN multi_bridge_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_shared_route_private.multi_bridge(
 legacy_chat_id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 branch_id uuid NOT NULL UNIQUE,legacy_count bigint NOT NULL CHECK(legacy_count>=0),
 participants jsonb NOT NULL,legacy_sequential boolean,legacy_updated_at timestamptz,state text NOT NULL CHECK(state IN('active','deleting','deleted'))
);
ALTER TABLE ravdic_shared_route_private.multi_bridge ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.multi_bridge FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.multi_legacy_stable(p_model text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT CASE p_model WHEN 'chatgpt' THEN 'gpt-6-sol' WHEN 'deepseek' THEN 'deepseek-v4-1-flash' WHEN 'gemini' THEN 'gemini-3-7-flash' END
$f$;
CREATE FUNCTION ravdic_shared_route_private.legacy_multi_state(p_chat uuid) RETURNS text
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
 SELECT state FROM ravdic_shared_route_private.multi_bridge WHERE legacy_chat_id=p_chat
$f$;
CREATE FUNCTION ravdic_shared_route_private.fence_legacy_multi() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE old_id uuid;new_id uuid;s text;
BEGIN
 IF TG_OP<>'INSERT' THEN IF TG_TABLE_NAME='multi_ai_chats' THEN old_id:=OLD.id;ELSE old_id:=OLD.chat_id;END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(old_id::text,41));
  s:=ravdic_shared_route_private.legacy_multi_state(old_id);
  IF s IS NOT NULL AND NOT (s='deleting' AND TG_OP='DELETE' AND current_user IN('postgres','service_role')) THEN RAISE EXCEPTION 'Shared Multi history requires current route' USING ERRCODE='42501';END IF;
 END IF;
 IF TG_OP<>'DELETE' THEN IF TG_TABLE_NAME='multi_ai_chats' THEN new_id:=NEW.id;ELSE new_id:=NEW.chat_id;END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(new_id::text,41));
  IF ravdic_shared_route_private.legacy_multi_state(new_id) IS NOT NULL THEN RAISE EXCEPTION 'Shared Multi history requires current route' USING ERRCODE='42501';END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $f$;
CREATE TRIGGER ravdic_shared_multi_chat_fence BEFORE INSERT OR UPDATE OR DELETE ON public.multi_ai_chats FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.fence_legacy_multi();
CREATE TRIGGER ravdic_shared_multi_message_fence BEFORE INSERT OR UPDATE OR DELETE ON public.multi_ai_messages FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.fence_legacy_multi();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.multi_legacy_stable(text),ravdic_shared_route_private.legacy_multi_state(uuid),ravdic_shared_route_private.fence_legacy_multi() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.legacy_multi_state(uuid),ravdic_shared_route_private.fence_legacy_multi() TO authenticated,service_role;
CREATE FUNCTION public.ai_shared_multi_bridge_bind_v2(p_expected uuid,p_chat uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;m text;c public.multi_ai_chats%ROWTYPE;b ravdic_shared_route_private.multi_bridge%ROWTYPE;participants jsonb;n bigint;branch uuid;
BEGIN
 u:=ravdic_legacy_envelope_private.assert_owner(p_expected);
 SELECT mode,multi_bridge_ready INTO STRICT m,ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF u IS NULL OR u IS DISTINCT FROM p_expected OR u IS DISTINCT FROM auth.uid() OR m<>'pilot' OR NOT ready OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.pilot_accounts WHERE user_id=u) THEN RAISE EXCEPTION 'Shared Multi bridge unavailable' USING ERRCODE='42501';END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_chat IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,42));PERFORM pg_advisory_xact_lock(hashtextextended(p_chat::text,41));
 SELECT * INTO b FROM ravdic_shared_route_private.multi_bridge WHERE legacy_chat_id=p_chat AND user_id=u;
 IF FOUND THEN RETURN jsonb_build_object('state',b.state,'chatId',b.legacy_chat_id,'branchId',b.branch_id,'legacyCount',b.legacy_count);END IF;
 SELECT * INTO c FROM public.multi_ai_chats WHERE id=p_chat AND user_id=u FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=p_chat) THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF length(btrim(c.title)) NOT BETWEEN 1 AND 200 OR length(c.title)>200 OR cardinality(c.selected_models) NOT BETWEEN 2 AND 3 OR (SELECT count(DISTINCT x) FROM unnest(c.selected_models) x)<>cardinality(c.selected_models) OR EXISTS(SELECT 1 FROM unnest(c.selected_models) x WHERE ravdic_shared_route_private.multi_legacy_stable(x) IS NULL) THEN RETURN jsonb_build_object('state','unsupported_metadata');END IF;
 -- Lock every existing legacy row in deterministic order before freezing; old append is fenced by mapped chat after bind.
 PERFORM 1 FROM public.multi_ai_messages WHERE chat_id=p_chat ORDER BY created_at,id FOR UPDATE;
 SELECT count(*) INTO n FROM public.multi_ai_messages WHERE chat_id=p_chat;
 IF n>5000 OR EXISTS(SELECT 1 FROM public.multi_ai_messages ml WHERE ml.chat_id=p_chat AND (ml.role NOT IN('user','assistant') OR length(btrim(ml.content))=0 OR length(ml.content)>100000 OR length(btrim(ml.speaker))=0 OR length(ml.speaker)>120 OR ml.attachments IS DISTINCT FROM '[]'::jsonb OR ml.citations IS DISTINCT FROM '[]'::jsonb OR ml.research_job_id IS NOT NULL OR (ml.role='user' AND ml.model_key IS NOT NULL) OR (ml.role='assistant' AND ravdic_shared_route_private.multi_legacy_stable(ml.model_key) IS NULL))) OR EXISTS(SELECT 1 FROM public.research_jobs WHERE multi_chat_id=p_chat) THEN RETURN jsonb_build_object('state','unsupported_content');END IF;
 IF EXISTS(SELECT 1 FROM public.multi_ai_messages l JOIN public.multi_memory_messages mm ON mm.id=l.id WHERE l.chat_id=p_chat) THEN RETURN jsonb_build_object('state','conflict');END IF;
 SELECT jsonb_agg(jsonb_build_object('modelId',ravdic_shared_route_private.multi_legacy_stable(x),'name',CASE x WHEN 'chatgpt' THEN 'GPT-6 Sol' WHEN 'deepseek' THEN 'DeepSeek' ELSE 'Gemini' END,'role','','tone','','instructions','','privateMemory','','length','long','avatar','model') ORDER BY ord) INTO participants FROM unnest(c.selected_models) WITH ORDINALITY AS a(x,ord);
 branch:=gen_random_uuid();INSERT INTO public.multi_memory_chats(id,user_id,created_at,title,pinned)VALUES(p_chat,u,c.created_at,c.title,false);
 INSERT INTO public.multi_memory_branches(id,chat_id,user_id)VALUES(branch,p_chat,u);
 INSERT INTO ravdic_shared_route_private.multi_bridge VALUES(p_chat,u,branch,n,participants,c.sequential_mode,c.updated_at,'active');
 RETURN jsonb_build_object('state','active','chatId',p_chat,'branchId',branch,'legacyCount',n);
END $f$;
CREATE FUNCTION public.multi_shared_rows_v2(p_user uuid,p_chat uuid,p_branch uuid)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at
 FROM public.multi_memory_messages m WHERE m.user_id=p_user AND m.chat_id=p_chat AND m.branch_id=p_branch
 UNION ALL
 SELECT l.id,row_number() OVER(ORDER BY l.created_at,l.id)-1,l.role,ravdic_shared_route_private.multi_legacy_stable(l.model_key),l.content,NULL::uuid,l.speaker,'model'::text,l.created_at
 FROM public.multi_ai_messages l JOIN ravdic_shared_route_private.multi_bridge b ON b.legacy_chat_id=l.chat_id
 WHERE b.user_id=p_user AND b.legacy_chat_id=p_chat AND b.branch_id=p_branch AND b.state='active'
$f$;
CREATE FUNCTION public.multi_shared_bridge_info_v2(p_user uuid,p_chat uuid,p_branch uuid)
 RETURNS TABLE(legacy_count bigint,participants jsonb,legacy_sequential boolean,legacy_updated_at timestamptz)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT b.legacy_count,b.participants,b.legacy_sequential,b.legacy_updated_at FROM ravdic_shared_route_private.multi_bridge b WHERE b.user_id=p_user AND b.legacy_chat_id=p_chat AND b.branch_id=p_branch AND b.state='active'
$f$;
CREATE FUNCTION public.multi_shared_delete_legacy_v2(p_user uuid,p_chats uuid[]) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.multi_bridge%ROWTYPE;n integer;
BEGIN
 FOR b IN SELECT * FROM ravdic_shared_route_private.multi_bridge WHERE user_id=p_user AND legacy_chat_id=ANY(p_chats) AND state='active' ORDER BY legacy_chat_id FOR UPDATE LOOP
  IF NOT EXISTS(SELECT 1 FROM public.multi_memory_chats WHERE id=b.legacy_chat_id AND user_id=p_user) OR EXISTS(SELECT 1 FROM public.multi_rounds WHERE user_id=p_user AND chat_id=b.legacy_chat_id AND status IN('ready','claimed','settlement_unknown')) OR EXISTS(SELECT 1 FROM public.multi_ai_messages WHERE chat_id=b.legacy_chat_id AND (attachments IS DISTINCT FROM '[]'::jsonb OR citations IS DISTINCT FROM '[]'::jsonb OR research_job_id IS NOT NULL)) OR EXISTS(SELECT 1 FROM public.research_jobs WHERE multi_chat_id=b.legacy_chat_id) THEN RAISE EXCEPTION 'multi_bridge_delete_conflict';END IF;
  UPDATE ravdic_shared_route_private.multi_bridge SET state='deleting' WHERE legacy_chat_id=b.legacy_chat_id AND user_id=p_user;
  DELETE FROM public.multi_ai_chats WHERE id=b.legacy_chat_id AND user_id=p_user;GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'multi_bridge_source_missing';END IF;
  UPDATE ravdic_shared_route_private.multi_bridge SET state='deleted',legacy_count=0,participants='[]',legacy_sequential=NULL,legacy_updated_at=NULL WHERE legacy_chat_id=b.legacy_chat_id AND user_id=p_user;
 END LOOP;
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_multi_bridge_bind_v2(uuid,uuid,boolean),public.multi_shared_rows_v2(uuid,uuid,uuid),public.multi_shared_bridge_info_v2(uuid,uuid,uuid),public.multi_shared_delete_legacy_v2(uuid,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_shared_multi_bridge_bind_v2(uuid,uuid,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.multi_shared_rows_v2(uuid,uuid,uuid),public.multi_shared_bridge_info_v2(uuid,uuid,uuid),public.multi_shared_delete_legacy_v2(uuid,uuid[]) TO service_role;
COMMIT;
