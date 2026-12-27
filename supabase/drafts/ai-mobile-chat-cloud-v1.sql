-- Authoritative account-scoped mobile conversations. Existing web chats are
-- not transformed or renamed. Deletion erases content but leaves a tiny tombstone.
CREATE TABLE public.ai_mobile_chat_records (
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 id text NOT NULL CHECK(id ~ '^[A-Za-z0-9._:-]{1,128}$'),
 revision bigint NOT NULL DEFAULT 1 CHECK(revision>0),
 deleted boolean NOT NULL DEFAULT false,
 deleting boolean NOT NULL DEFAULT false,
 payload jsonb,
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(user_id,id),
 CHECK((deleted AND NOT deleting AND payload IS NULL) OR (NOT deleted AND ((deleting AND payload IS NULL) OR (payload IS NOT NULL AND jsonb_typeof(payload)='object' AND octet_length(payload::text)<=1000000))))
);
ALTER TABLE public.ai_mobile_chat_records ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ai_mobile_chat_records FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ai_mobile_chat_cloud_authorized_v1(p_expected_user uuid) RETURNS boolean
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT auth.uid() IS NOT NULL AND auth.uid()=p_expected_user
 AND EXISTS(SELECT 1 FROM auth.users u WHERE u.id=p_expected_user AND NOT coalesce(u.is_anonymous,false) AND (u.email_confirmed_at IS NOT NULL OR u.phone_confirmed_at IS NOT NULL))
 AND (NOT EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=p_expected_user AND f.status::text='verified') OR coalesce(auth.jwt()->>'aal','')='aal2');
$$;
REVOKE ALL ON FUNCTION public.ai_mobile_chat_cloud_authorized_v1(uuid) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ai_mobile_chat_cloud_capabilities_v1(p_expected_user uuid)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;
 RETURN jsonb_build_object('version',1,'cloud_current',true,'max_messages',1000,'max_bytes',1000000,'tombstones',true);
END;$$;
CREATE FUNCTION public.ai_mobile_chat_payload_valid_v1(p_user uuid,p_id text,payload jsonb)
 RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE messages jsonb;roles jsonb;files jsonb; n integer; item jsonb; objpath text; legacy uuid;
BEGIN
 IF payload IS NULL OR jsonb_typeof(payload)<>'object' OR octet_length(payload::text)>1000000
 OR NOT(payload ?& ARRAY['title','model','model_id','messages','roles','pinned','archived','uncertain','error','attachments'])
 OR (payload-ARRAY['title','model','model_id','messages','roles','pinned','archived','uncertain','error','attachments'])<>'{}'::jsonb
 OR jsonb_typeof(payload->'title') IS DISTINCT FROM 'string' OR length(trim(payload->>'title')) NOT BETWEEN 1 AND 200
 OR jsonb_typeof(payload->'model') IS DISTINCT FROM 'string' OR length(trim(payload->>'model')) NOT BETWEEN 1 AND 120
 OR jsonb_typeof(payload->'model_id') IS DISTINCT FROM 'string' OR (payload->>'model_id') !~ '^[a-z0-9][a-z0-9-]{0,80}$'
 OR jsonb_typeof(payload->'pinned') IS DISTINCT FROM 'boolean' OR jsonb_typeof(payload->'archived') IS DISTINCT FROM 'boolean'
 OR jsonb_typeof(payload->'uncertain') IS DISTINCT FROM 'boolean'
 OR (payload->'error'<>'null'::jsonb AND (jsonb_typeof(payload->'error') IS DISTINCT FROM 'string' OR length(payload->>'error') NOT BETWEEN 1 AND 120))
 THEN RETURN false;END IF;
 messages:=payload->'messages';roles:=payload->'roles';files:=payload->'attachments';
 IF jsonb_typeof(messages) IS DISTINCT FROM 'array' OR jsonb_typeof(roles) IS DISTINCT FROM 'array' OR jsonb_typeof(files) IS DISTINCT FROM 'array' THEN RETURN false;END IF;
 n:=jsonb_array_length(messages);
 IF n<1 OR n>1000 OR jsonb_array_length(roles)<>n OR jsonb_array_length(files)>4
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(messages) m WHERE jsonb_typeof(m)<>'string' OR length(trim(m#>>'{}')) NOT BETWEEN 1 AND 100000)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(roles) r WHERE jsonb_typeof(r)<>'string' OR r#>>'{}' NOT IN ('user','assistant'))
 THEN RETURN false;END IF;
 IF jsonb_array_length(files)>0 THEN
  IF p_id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN false;END IF;
  legacy:=p_id::uuid;
  IF NOT EXISTS(SELECT 1 FROM public.ai_chats WHERE id=legacy AND user_id=p_user) THEN RETURN false;END IF;
  FOR item IN SELECT * FROM jsonb_array_elements(files) LOOP
   objpath:=item->>'path';
   IF jsonb_typeof(item)<>'object' OR NOT(item ?& ARRAY['path','name','mime','size']) OR (item-ARRAY['path','name','mime','size'])<>'{}'::jsonb
   OR jsonb_typeof(item->'path') IS DISTINCT FROM 'string' OR jsonb_typeof(item->'name') IS DISTINCT FROM 'string'
   OR jsonb_typeof(item->'mime') IS DISTINCT FROM 'string' OR jsonb_typeof(item->'size') IS DISTINCT FROM 'number'
   OR left(objpath,length(p_user::text||'/chat/'||p_id||'/'))<>p_user::text||'/chat/'||p_id||'/'
   OR split_part(objpath,'/',4) !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.[a-z0-9]{2,5}$'
   OR array_length(string_to_array(objpath,'/'),1)<>4
   OR NOT EXISTS(SELECT 1 FROM public.ai_messages m WHERE m.chat_id=legacy AND m.role='user' AND m.attachments @> jsonb_build_array(item))
   THEN RETURN false;END IF;
  END LOOP;
 END IF;
 RETURN true;
END;$$;
CREATE FUNCTION public.ai_mobile_chat_linked_ids_v1(p_user uuid,p_id text) RETURNS uuid[]
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE legacy uuid;linked uuid[];
BEGIN
 IF p_id~'^(cloud-)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN legacy:=replace(p_id,'cloud-','')::uuid;END IF;
 SELECT coalesce(array_agg(c.id),'{}'::uuid[]) INTO linked FROM public.ai_chats c
 WHERE c.user_id=p_user AND (c.id=legacy OR EXISTS(SELECT 1 FROM public.ai_sync_import_map m WHERE m.user_id=p_user AND m.entity_kind='chat' AND m.local_id=p_id AND m.target_id=c.id));
 RETURN linked;
END;$$;
REVOKE ALL ON FUNCTION public.ai_mobile_chat_linked_ids_v1(uuid,text) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ai_mobile_chat_cloud_prepare_delete_v1(p_expected_user uuid,p_id text,p_revision bigint,p_confirmed boolean)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE old public.ai_mobile_chat_records%ROWTYPE; rev bigint;
BEGIN
 IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','consent_required');END IF;
 IF p_id IS NULL OR p_id!~'^[A-Za-z0-9._:-]{1,128}$' OR p_revision IS NULL OR p_revision<0 THEN RETURN jsonb_build_object('status','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_expected_user::text||':cloud-chat:'||p_id,0));
 SELECT * INTO old FROM public.ai_mobile_chat_records WHERE user_id=p_expected_user AND id=p_id FOR UPDATE;
 IF FOUND THEN
  IF old.deleted THEN RETURN jsonb_build_object('status','deleted','revision',old.revision);END IF;
  IF old.deleting THEN RETURN jsonb_build_object('status','ready','revision',old.revision,'linked_ids',public.ai_mobile_chat_linked_ids_v1(p_expected_user,p_id));END IF;
  IF p_revision<>old.revision THEN RETURN jsonb_build_object('status','conflict','revision',old.revision);END IF;
  rev:=old.revision+1;
  UPDATE public.ai_mobile_chat_records SET revision=rev,deleting=true,updated_at=clock_timestamp() WHERE user_id=p_expected_user AND id=p_id;
 ELSE
  IF p_revision<>0 THEN RETURN jsonb_build_object('status','conflict','revision',0);END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_expected_user::text||':cloud-chat-capacity',0));
  IF (SELECT count(*) FROM public.ai_mobile_chat_records WHERE user_id=p_expected_user)>=5000 THEN RETURN jsonb_build_object('status','capacity');END IF;
  rev:=1;
  INSERT INTO public.ai_mobile_chat_records(user_id,id,revision,deleting) VALUES(p_expected_user,p_id,rev,true);
 END IF;
 RETURN jsonb_build_object('status','ready','revision',rev,'linked_ids',public.ai_mobile_chat_linked_ids_v1(p_expected_user,p_id));
END;$$;
CREATE FUNCTION public.ai_mobile_chat_cloud_write_v1(p_expected_user uuid,p_id text,p_revision bigint,p_payload jsonb,p_deleted boolean,p_confirmed boolean)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE old public.ai_mobile_chat_records%ROWTYPE;newrev bigint; legacy uuid; prefix text; linked uuid[];
BEGIN
 IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;
 IF p_id IS NULL OR p_id !~ '^[A-Za-z0-9._:-]{1,128}$' OR p_revision IS NULL OR p_revision<0 OR p_deleted IS NULL THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF p_deleted THEN
  IF p_confirmed IS DISTINCT FROM true OR p_payload IS NOT NULL THEN RETURN jsonb_build_object('status','consent_required');END IF;
 ELSE
  IF NOT public.ai_mobile_chat_payload_valid_v1(p_expected_user,p_id,p_payload) THEN RETURN jsonb_build_object('status','invalid');END IF;
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_expected_user::text||':cloud-chat:'||p_id,0));
 SELECT * INTO old FROM public.ai_mobile_chat_records WHERE user_id=p_expected_user AND id=p_id FOR UPDATE;
 IF FOUND THEN
  IF old.deleted THEN
   IF p_deleted THEN RETURN jsonb_build_object('status','replayed','revision',old.revision);END IF;
   RETURN jsonb_build_object('status','deleted','revision',old.revision);
  END IF;
  IF old.deleting AND NOT p_deleted THEN RETURN jsonb_build_object('status','deleting','revision',old.revision);END IF;
  IF p_deleted AND NOT old.deleting THEN RETURN jsonb_build_object('status','prepare_required','revision',old.revision);END IF;
  IF NOT p_deleted AND old.payload=p_payload THEN RETURN jsonb_build_object('status','replayed','revision',old.revision);END IF;
  IF p_revision<>old.revision THEN RETURN jsonb_build_object('status','conflict','revision',old.revision);END IF;
  newrev:=old.revision+1;
 ELSE
  IF p_deleted THEN RETURN jsonb_build_object('status','prepare_required','revision',0);END IF;
  IF p_revision<>0 THEN RETURN jsonb_build_object('status','conflict','revision',0);END IF;
  -- Serialize cap check across different chat IDs from the same account.
  PERFORM pg_advisory_xact_lock(hashtextextended(p_expected_user::text||':cloud-chat-capacity',0));
  IF (SELECT count(*) FROM public.ai_mobile_chat_records WHERE user_id=p_expected_user)>=5000 THEN RETURN jsonb_build_object('status','capacity');END IF;
  newrev:=1;
 END IF;
 IF p_deleted THEN
  -- Legacy imports may have a different server chat ID. Resolve only explicit
  -- own mappings and the exact linked UUID; no title/date/model guessing.
  linked:=public.ai_mobile_chat_linked_ids_v1(p_expected_user,p_id);
  FOREACH legacy IN ARRAY linked LOOP
   prefix:=p_expected_user::text||'/chat/'||legacy::text||'/';
   IF EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND left(name,length(prefix))=prefix) THEN RETURN jsonb_build_object('status','attachments_remaining');END IF;
  END LOOP;
  DELETE FROM public.ai_chats WHERE user_id=p_expected_user AND id=ANY(linked);
 END IF;
 IF newrev=1 THEN
  INSERT INTO public.ai_mobile_chat_records(user_id,id,revision,deleted,payload) VALUES(p_expected_user,p_id,newrev,p_deleted,p_payload);
 ELSE
  UPDATE public.ai_mobile_chat_records SET revision=newrev,deleted=p_deleted,deleting=false,payload=p_payload,updated_at=clock_timestamp() WHERE user_id=p_expected_user AND id=p_id;
 END IF;
 RETURN jsonb_build_object('status','saved','revision',newrev);
END;$$;
CREATE FUNCTION public.ai_mobile_chat_cloud_list_v1(p_expected_user uuid,p_after text DEFAULT NULL)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE result_rows jsonb; next_id text;
BEGIN
 IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;
 IF p_after IS NOT NULL AND p_after !~ '^[A-Za-z0-9._:-]{1,128}$' THEN RAISE EXCEPTION 'invalid cursor' USING ERRCODE='22023';END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(s) ORDER BY s.id),'[]'::jsonb),max(s.id) INTO result_rows,next_id FROM (
  SELECT id,revision,deleted,deleting,payload,updated_at FROM public.ai_mobile_chat_records
  WHERE user_id=p_expected_user AND (p_after IS NULL OR id>p_after) ORDER BY id LIMIT 5
 ) s;
 IF jsonb_array_length(result_rows)<5 THEN next_id:=NULL;END IF;
 RETURN jsonb_build_object('rows',result_rows,'next_after',next_id);
END;$$;
REVOKE ALL ON FUNCTION public.ai_mobile_chat_cloud_capabilities_v1(uuid),public.ai_mobile_chat_payload_valid_v1(uuid,text,jsonb),
 public.ai_mobile_chat_cloud_prepare_delete_v1(uuid,text,bigint,boolean),public.ai_mobile_chat_cloud_write_v1(uuid,text,bigint,jsonb,boolean,boolean),public.ai_mobile_chat_cloud_list_v1(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ai_mobile_chat_cloud_capabilities_v1(uuid),
 public.ai_mobile_chat_cloud_prepare_delete_v1(uuid,text,bigint,boolean),public.ai_mobile_chat_cloud_write_v1(uuid,text,bigint,jsonb,boolean,boolean),public.ai_mobile_chat_cloud_list_v1(uuid,text) TO authenticated;
