-- Linear ordinary-chat system instructions, default-off, no paid calls.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN linear_system_prompt_ready boolean NOT NULL DEFAULT false;
CREATE FUNCTION ravdic_chat_profile_private.linear_system(p_owner uuid,p_chat uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce((SELECT p.system_instructions FROM ravdic_chat_profile_private.profiles p
 JOIN public.ai_chats c ON c.id=p.chat_id AND c.user_id=p.owner_id JOIN ravdic_shared_route_private.heads h ON h.chat_id=c.id AND h.user_id=c.user_id AND h.state='active'
 WHERE p.owner_id=p_owner AND p.chat_id=p_chat AND EXISTS(SELECT 1 FROM ravdic_shared_route_private.control WHERE singleton AND linear_system_prompt_ready)), '')
$f$;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.context_window(p_owner uuid,p_chat uuid,p_last uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE recent jsonb;instruction text;ctx jsonb;sys uuid;total bigint;BEGIN
 IF ravdic_chat_branch_private.has_branches(p_owner,p_chat) THEN RETURN ravdic_chat_branch_private.branch_context(p_owner,p_chat,p_last);END IF;
 instruction:=ravdic_chat_profile_private.linear_system(p_owner,p_chat);
 IF NOT ravdic_chat_memory_private.context_enabled(p_owner,p_chat) THEN
  ctx:=ravdic_shared_route_private.context_recent_memory_v1(p_owner,p_chat,p_last,CASE WHEN instruction<>'' THEN 39 ELSE 40 END);
 ELSE
  recent:=ravdic_shared_route_private.context_recent_memory_v1(p_owner,p_chat,p_last,28);
  IF recent->>'state'<>'ready' THEN RETURN recent;END IF;
  ctx:=ravdic_chat_memory_private.augment(p_owner,p_chat,p_last,recent->'messages');
 END IF;
 IF instruction='' OR ctx->>'state'<>'ready' THEN RETURN ctx;END IF;
 SELECT coalesce(sum(octet_length(m->>'content')),0) INTO total FROM jsonb_array_elements(ctx->'messages') m;
 sys:=md5('ravdic-linear-system:'||p_owner||':'||p_chat)::uuid;
 IF total+octet_length(instruction)>60000 OR jsonb_array_length(ctx->'messages')>=40 OR octet_length(instruction)>6000
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ctx->'messages') m WHERE m->>'id'=sys::text) THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 RETURN jsonb_build_object('state','ready','messages',jsonb_build_array(jsonb_build_object('id',sys,'role','system','content',instruction,'attachments','[]'::jsonb,'citations','[]'::jsonb,'research_job_id',NULL))||(ctx->'messages'));
END $f$;
CREATE OR REPLACE FUNCTION public.ai_chat_profile_read_v3(p_expected uuid,p_chats uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;rows jsonb;BEGIN
 u:=ravdic_shared_route_private.assert_metadata_owner(p_expected);
 SELECT chat_profile_ready INTO ready FROM ravdic_shared_route_private.control WHERE singleton;
 IF NOT ready THEN RETURN jsonb_build_object('state','disabled');END IF;
 IF p_chats IS NULL OR cardinality(p_chats)>100 OR array_position(p_chats,NULL) IS NOT NULL OR cardinality(p_chats)<>(SELECT count(DISTINCT ids.chat_id) FROM unnest(p_chats) AS ids(chat_id)) THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_chats) AS ids(chat_id) WHERE NOT EXISTS(SELECT 1 FROM public.ai_chats c JOIN ravdic_shared_route_private.heads h ON h.chat_id=c.id AND h.user_id=c.user_id WHERE c.id=ids.chat_id AND c.user_id=u AND h.state='active')) THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('chatId',h.chat_id,'revision',h.revision,'pinned',coalesce(p.pinned,false),'archived',coalesce(p.archived,false),'systemInstructions',coalesce(p.system_instructions,''),'instructionsDispatchReady',CASE WHEN ravdic_chat_branch_private.has_branches(u,h.chat_id) THEN (SELECT branch_prompt_ready AND chat_branch_dispatch_ready FROM ravdic_shared_route_private.control WHERE singleton) ELSE (SELECT linear_system_prompt_ready FROM ravdic_shared_route_private.control WHERE singleton) END) ORDER BY h.chat_id),'[]'::jsonb) INTO rows FROM ravdic_shared_route_private.heads h LEFT JOIN ravdic_chat_profile_private.profiles p ON (p.owner_id,p.chat_id)=(h.user_id,h.chat_id) WHERE h.user_id=u AND h.chat_id=ANY(p_chats) AND h.state='active';
 RETURN jsonb_build_object('state','ok','rows',rows);
END $f$;

REVOKE ALL ON FUNCTION ravdic_chat_profile_private.linear_system(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler;
GRANT USAGE ON SCHEMA ravdic_chat_profile_private TO ravdic_shared_writer,ravdic_shared_settler;
GRANT EXECUTE ON FUNCTION ravdic_chat_profile_private.linear_system(uuid,uuid) TO ravdic_shared_writer,ravdic_shared_settler;
-- System instructions participate in the existing immutable context digest; enable only with
-- the verified gateway split and real context/token pricing. No actual provider here.
ROLLBACK;
