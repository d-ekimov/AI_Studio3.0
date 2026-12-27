-- Separate immutable ordinary-chat snapshots preserve all stable model IDs.
-- Never rewrite ai_chats, project/task snapshots, attachments, or web aliases.
CREATE TABLE public.ai_mobile_chat_snapshots (
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 id uuid NOT NULL DEFAULT gen_random_uuid(),
 source_id text NOT NULL CHECK(source_id ~ '^[a-zA-Z0-9._:-]{1,128}$'),
 payload jsonb NOT NULL CHECK(jsonb_typeof(payload)='object' AND octet_length(payload::text)<=1000000),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(user_id,id)
);
CREATE INDEX ai_mobile_chat_snapshots_history ON public.ai_mobile_chat_snapshots(user_id,created_at DESC,id DESC);
CREATE INDEX ai_mobile_chat_snapshots_source ON public.ai_mobile_chat_snapshots(user_id,source_id,created_at DESC);
ALTER TABLE public.ai_mobile_chat_snapshots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ai_mobile_chat_snapshots FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ai_mobile_chat_snapshot_capabilities_v1(p_expected_user uuid) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_expected_user THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('version',1,'mobile_plain_chat_snapshots',true,'max_messages',1000,'max_bytes',1000000);
END; $$;
CREATE FUNCTION public.ai_mobile_chat_snapshot_write_v1(p_expected_user uuid,p_source_id text,p_payload jsonb,p_confirmed boolean)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE ident uuid; messages jsonb; roles jsonb; n integer;
BEGIN
 IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_expected_user THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501'; END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','consent_required'); END IF;
 IF p_source_id IS NULL OR p_source_id !~ '^[a-zA-Z0-9._:-]{1,128}$' OR p_source_id LIKE 'cloud-%' OR p_source_id LIKE 'mobile-cloud-%'
 OR p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR octet_length(p_payload::text)>1000000
 OR NOT (p_payload ?& ARRAY['title','model','model_id','messages','roles','pinned','archived'])
 OR (p_payload-ARRAY['title','model','model_id','messages','roles','pinned','archived'])<>'{}'::jsonb
 OR jsonb_typeof(p_payload->'title') IS DISTINCT FROM 'string' OR length(trim(p_payload->>'title')) NOT BETWEEN 1 AND 200
 OR jsonb_typeof(p_payload->'model') IS DISTINCT FROM 'string' OR length(trim(p_payload->>'model')) NOT BETWEEN 1 AND 120
 OR jsonb_typeof(p_payload->'model_id') IS DISTINCT FROM 'string' OR p_payload->>'model_id' !~ '^[a-z0-9][a-z0-9-]{0,80}$'
 OR jsonb_typeof(p_payload->'pinned') IS DISTINCT FROM 'boolean' OR jsonb_typeof(p_payload->'archived') IS DISTINCT FROM 'boolean'
 THEN RETURN jsonb_build_object('status','invalid'); END IF;
 messages:=p_payload->'messages';roles:=p_payload->'roles';
 IF jsonb_typeof(messages) IS DISTINCT FROM 'array' OR jsonb_typeof(roles) IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 n:=jsonb_array_length(messages);
 IF n<1 OR n>1000 OR jsonb_array_length(roles)<>n OR EXISTS(SELECT 1 FROM jsonb_array_elements(messages) m WHERE jsonb_typeof(m)<>'string' OR length(trim(m#>>'{}')) NOT BETWEEN 1 AND 100000)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(roles) r WHERE jsonb_typeof(r)<>'string' OR r#>>'{}' NOT IN ('user','assistant'))
 THEN RETURN jsonb_build_object('status','invalid'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_expected_user::text||':mobile-chat-snapshots',0));
 SELECT s.id INTO ident FROM public.ai_mobile_chat_snapshots s WHERE s.user_id=p_expected_user AND s.source_id=p_source_id AND s.payload=p_payload ORDER BY s.created_at DESC LIMIT 1;
 IF ident IS NOT NULL THEN RETURN jsonb_build_object('status','replayed','id',ident); END IF;
 IF (SELECT count(*) FROM public.ai_mobile_chat_snapshots WHERE user_id=p_expected_user)>=2000
 OR (SELECT count(*) FROM public.ai_mobile_chat_snapshots WHERE user_id=p_expected_user AND source_id=p_source_id)>=20
 THEN RETURN jsonb_build_object('status','capacity'); END IF;
 INSERT INTO public.ai_mobile_chat_snapshots(user_id,source_id,payload) VALUES(p_expected_user,p_source_id,p_payload) RETURNING id INTO ident;
 RETURN jsonb_build_object('status','created','id',ident);
END; $$;
CREATE FUNCTION public.ai_mobile_chat_snapshot_list_v1(p_expected_user uuid,p_after uuid DEFAULT NULL)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE cursor_time timestamptz; result jsonb;
BEGIN
 IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_expected_user THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501'; END IF;
 IF p_after IS NOT NULL THEN SELECT created_at INTO cursor_time FROM public.ai_mobile_chat_snapshots WHERE user_id=p_expected_user AND id=p_after;
  IF cursor_time IS NULL THEN RAISE EXCEPTION 'invalid cursor' USING ERRCODE='22023'; END IF;
 END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(s) ORDER BY s.created_at DESC,s.id DESC),'[]'::jsonb) INTO result FROM (
  SELECT id,source_id,created_at,payload->>'title' AS title,payload->>'model' AS model,payload->>'model_id' AS model_id,
   jsonb_array_length(payload->'messages') AS message_count FROM public.ai_mobile_chat_snapshots
  WHERE user_id=p_expected_user AND (p_after IS NULL OR (created_at,id)<(cursor_time,p_after))
  ORDER BY created_at DESC,id DESC LIMIT 50
 ) s;
 RETURN result;
END; $$;
CREATE FUNCTION public.ai_mobile_chat_snapshot_get_v1(p_expected_user uuid,p_id uuid)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE s public.ai_mobile_chat_snapshots%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_expected_user THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM public.ai_mobile_chat_snapshots WHERE user_id=p_expected_user AND id=p_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;
 RETURN jsonb_build_object('status','ready','id',s.id,'source_id',s.source_id,'payload',s.payload);
END; $$;
REVOKE ALL ON FUNCTION public.ai_mobile_chat_snapshot_capabilities_v1(uuid),
 public.ai_mobile_chat_snapshot_write_v1(uuid,text,jsonb,boolean),public.ai_mobile_chat_snapshot_list_v1(uuid,uuid),
 public.ai_mobile_chat_snapshot_get_v1(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ai_mobile_chat_snapshot_capabilities_v1(uuid),
 public.ai_mobile_chat_snapshot_write_v1(uuid,text,jsonb,boolean),public.ai_mobile_chat_snapshot_list_v1(uuid,uuid),
 public.ai_mobile_chat_snapshot_get_v1(uuid,uuid) TO authenticated;
