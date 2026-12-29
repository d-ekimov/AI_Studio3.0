-- DRAFT replacement of native Multi list/restore, compatible with the existing RPC wire shape.
-- No message copy: union helper reads legacy source only for an active mapping.
CREATE OR REPLACE FUNCTION public.multi_041_list(p_user uuid,p_query text,p_before timestamptz,p_chat uuid,p_branch uuid,p_pinned boolean,p_limit integer)
 RETURNS TABLE(chat_id uuid,branch_id uuid,updated_at timestamptz,title text,participants jsonb,history_mode text,share_previous boolean,round_id uuid,round_status text,pinned boolean,created_at timestamptz,last_message text,participant_count integer)
 LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT b.chat_id,b.id,coalesce(r.updated_at,bridge.legacy_updated_at,c.created_at),coalesce(c.title,left(first_msg.content,120),left(r.plan->>'prompt',120)),coalesce(r.plan->'participants',bridge.participants),
 coalesce(r.plan->>'historyMode','standard'),coalesce((r.plan->>'sharePreviousRounds')::boolean,true),r.id,r.status,c.pinned,c.created_at,left(last_msg.content,250),jsonb_array_length(coalesce(r.plan->'participants',bridge.participants))
 FROM public.multi_memory_branches b
 JOIN public.multi_memory_chats c ON c.id=b.chat_id AND c.user_id=p_user
 LEFT JOIN LATERAL (SELECT x.id,x.updated_at,x.plan,x.status FROM public.multi_rounds x WHERE x.branch_id=b.id AND x.user_id=p_user ORDER BY x.updated_at DESC,x.id DESC LIMIT 1) r ON true
 LEFT JOIN LATERAL public.multi_shared_bridge_info_v2(p_user,b.chat_id,b.id) bridge ON true
 LEFT JOIN LATERAL (SELECT msg.content FROM public.multi_shared_rows_v2(p_user,b.chat_id,b.id) msg ORDER BY msg.sequence_no LIMIT 1) first_msg ON true
 LEFT JOIN LATERAL (SELECT msg.content FROM public.multi_shared_rows_v2(p_user,b.chat_id,b.id) msg ORDER BY msg.sequence_no DESC LIMIT 1) last_msg ON true
 WHERE b.user_id=p_user AND (r.id IS NOT NULL OR bridge.legacy_count IS NOT NULL)
 AND (coalesce(p_query,'')='' OR position(lower(p_query) in lower(coalesce(c.title,first_msg.content,r.plan->>'prompt','')))>0 OR EXISTS(SELECT 1 FROM public.multi_shared_rows_v2(p_user,b.chat_id,b.id) sm WHERE to_tsvector('simple',sm.content) @@ plainto_tsquery('simple',p_query)))
 AND (p_before IS NULL OR (c.pinned,coalesce(r.updated_at,bridge.legacy_updated_at,c.created_at),b.chat_id,b.id)<(p_pinned,p_before,p_chat,p_branch))
 ORDER BY c.pinned DESC,coalesce(r.updated_at,bridge.legacy_updated_at,c.created_at) DESC,b.chat_id DESC,b.id DESC LIMIT greatest(1,least(p_limit,101));
$f$;
CREATE OR REPLACE FUNCTION public.multi_041_restore(p_user uuid,p_chat uuid,p_branch uuid,p_before bigint,p_limit integer)
 RETURNS TABLE(id uuid,sequence_no bigint,role text,participant_id text,content text,round_id uuid,speaker text,avatar text,created_at timestamptz)
 LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT m.id,m.sequence_no,m.role,m.participant_id,m.content,m.round_id,m.speaker,m.avatar,m.created_at
 FROM public.multi_shared_rows_v2(p_user,p_chat,p_branch) m WHERE (p_before IS NULL OR m.sequence_no<p_before)
 ORDER BY m.sequence_no DESC LIMIT greatest(1,least(p_limit,21));
$f$;
