-- Rollback-only canonical chat profile; no dispatch/system-prompt change or branch guess.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN chat_profile_ready boolean NOT NULL DEFAULT false;
CREATE SCHEMA ravdic_chat_profile_private;
REVOKE ALL ON SCHEMA ravdic_chat_profile_private FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE ravdic_chat_profile_private.profiles(owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,chat_id uuid PRIMARY KEY REFERENCES public.ai_chats(id) ON DELETE CASCADE,
 pinned boolean NOT NULL DEFAULT false,archived boolean NOT NULL DEFAULT false,system_instructions text NOT NULL DEFAULT '' CHECK(octet_length(system_instructions)<=6000),updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),UNIQUE(owner_id,chat_id));
CREATE TABLE ravdic_chat_profile_private.receipts(owner_id uuid NOT NULL,chat_id uuid NOT NULL,request_id uuid NOT NULL,fingerprint bytea NOT NULL,revision bigint NOT NULL,PRIMARY KEY(owner_id,request_id),FOREIGN KEY(owner_id,chat_id) REFERENCES ravdic_chat_profile_private.profiles(owner_id,chat_id) ON DELETE CASCADE);
ALTER TABLE ravdic_chat_profile_private.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_chat_profile_private.receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_chat_profile_private FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ai_chat_profile_read_v3(p_expected uuid,p_chats uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;rows jsonb;BEGIN
 u:=ravdic_shared_route_private.assert_metadata_owner(p_expected);
 SELECT chat_profile_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_chats IS NULL OR cardinality(p_chats)>100 OR array_position(p_chats,NULL) IS NOT NULL OR cardinality(p_chats)<>(SELECT count(DISTINCT ids.chat_id) FROM unnest(p_chats) AS ids(chat_id)) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_chats) AS ids(chat_id) WHERE NOT EXISTS(SELECT 1 FROM public.ai_chats c JOIN ravdic_shared_route_private.heads h ON h.chat_id=c.id AND h.user_id=c.user_id WHERE c.id=ids.chat_id AND c.user_id=u AND h.state='active')) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('chatId',h.chat_id,'revision',h.revision,'pinned',coalesce(p.pinned,false),'archived',coalesce(p.archived,false),'systemInstructions',coalesce(p.system_instructions,''),'instructionsDispatchReady',false) ORDER BY h.chat_id),'[]'::jsonb) INTO rows FROM ravdic_shared_route_private.heads h LEFT JOIN ravdic_chat_profile_private.profiles p ON (p.owner_id,p.chat_id)=(h.user_id,h.chat_id) WHERE h.user_id=u AND h.chat_id=ANY(p_chats) AND h.state='active';
 RETURN jsonb_build_object('state','ok','rows',rows);
END $f$;
CREATE FUNCTION public.ai_chat_profile_change_v3(p_expected uuid,p_chat uuid,p_request uuid,p_revision bigint,p_action text,p_confirmed boolean,p_value boolean DEFAULT NULL,p_instructions text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;h ravdic_shared_route_private.heads%ROWTYPE;r ravdic_chat_profile_private.receipts%ROWTYPE;fp bytea;nr bigint;BEGIN
 u:=ravdic_shared_route_private.assert_metadata_owner(p_expected);
 SELECT chat_profile_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_revision IS NULL OR p_confirmed IS DISTINCT FROM true OR p_action IS NULL OR p_action NOT IN('pin','archive','instructions') OR (p_action='instructions' AND (p_value IS NOT NULL OR p_instructions IS NULL OR octet_length(p_instructions)>6000)) OR (p_action IN('pin','archive') AND (p_value IS NULL OR p_instructions IS NOT NULL)) THEN RETURN jsonb_build_object('state','invalid');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=p_chat FOR UPDATE;
 IF NOT FOUND OR h.state<>'active' OR NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=p_chat AND user_id=u) THEN RETURN jsonb_build_object('state','not_found');END IF;
 fp:=sha256(convert_to(jsonb_build_array(p_chat,p_revision,p_action,p_value,p_instructions,p_confirmed)::text,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended('chat-profile:'||u||':'||p_request,0));
 SELECT * INTO r FROM ravdic_chat_profile_private.receipts WHERE owner_id=u AND request_id=p_request;
 IF FOUND THEN RETURN jsonb_build_object('state',CASE WHEN r.chat_id=p_chat AND r.fingerprint=fp THEN 'replayed' ELSE 'request_conflict' END,'revision',r.revision);END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending','revision',h.revision);END IF;
 INSERT INTO ravdic_chat_profile_private.profiles(owner_id,chat_id) VALUES(u,p_chat) ON CONFLICT(chat_id) DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM ravdic_chat_profile_private.profiles WHERE owner_id=u AND chat_id=p_chat) THEN RAISE EXCEPTION 'Profile identity mismatch' USING ERRCODE='42501';END IF;
 UPDATE ravdic_chat_profile_private.profiles SET pinned=CASE WHEN p_action='pin' THEN p_value ELSE pinned END,archived=CASE WHEN p_action='archive' THEN p_value ELSE archived END,system_instructions=CASE WHEN p_action='instructions' THEN p_instructions ELSE system_instructions END,updated_at=clock_timestamp() WHERE owner_id=u AND chat_id=p_chat;
 nr:=h.revision+1;UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=u AND chat_id=p_chat;
 INSERT INTO ravdic_chat_profile_private.receipts VALUES(u,p_chat,p_request,fp,nr);
 RETURN jsonb_build_object('state','saved','revision',nr);
END $f$;
REVOKE ALL ON FUNCTION public.ai_chat_profile_read_v3(uuid,uuid[]),public.ai_chat_profile_change_v3(uuid,uuid,uuid,bigint,text,boolean,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
-- Future exact approved grants/UI integration. Storing instructions is not routing them.
ROLLBACK;
