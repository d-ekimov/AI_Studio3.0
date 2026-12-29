-- Reproducible DDL of the separately approved default-disabled production installation, migration 20261229144257.
-- The operator transaction additionally guarded the specific fresh backup and existing schema; private snapshot digests are not stored in Git. Never activates the pilot.
BEGIN;
CREATE SCHEMA ravdic_legacy_envelope_private;
REVOKE ALL ON SCHEMA ravdic_legacy_envelope_private FROM PUBLIC,anon,authenticated;
CREATE TABLE ravdic_legacy_envelope_private.control(singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),mode text NOT NULL CHECK(mode IN('disabled','pilot')));
INSERT INTO ravdic_legacy_envelope_private.control(singleton,mode) VALUES(true,'disabled');
CREATE TABLE ravdic_legacy_envelope_private.pilot_accounts(user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE);
ALTER TABLE ravdic_legacy_envelope_private.control ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_legacy_envelope_private.pilot_accounts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA ravdic_legacy_envelope_private FROM PUBLIC,anon,authenticated;
CREATE FUNCTION ravdic_legacy_envelope_private.assert_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE a uuid:=auth.uid();jwt jsonb:=auth.jwt();sid text;sess auth.sessions%ROWTYPE;mode_value text;
BEGIN
 SELECT mode INTO mode_value FROM ravdic_legacy_envelope_private.control WHERE singleton=true;
 IF mode_value IS DISTINCT FROM 'pilot' OR a IS NULL OR a IS DISTINCT FROM p_expected OR NOT EXISTS(SELECT 1 FROM ravdic_legacy_envelope_private.pilot_accounts WHERE user_id=a) THEN RAISE EXCEPTION 'Closed preview unavailable' USING ERRCODE='42501';END IF;
 sid:=jwt->>'session_id';
 IF jwt->>'role' IS DISTINCT FROM 'authenticated' OR jwt->>'client_id' IS NOT NULL OR sid IS NULL OR sid !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501';END IF;
 SELECT * INTO sess FROM auth.sessions WHERE id=sid::uuid AND user_id=a AND oauth_client_id IS NULL AND (not_after IS NULL OR not_after>statement_timestamp());
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=a AND u.deleted_at IS NULL AND NOT u.is_anonymous AND (u.banned_until IS NULL OR u.banned_until<=statement_timestamp()) AND (u.email_confirmed_at IS NOT NULL OR u.phone_confirmed_at IS NOT NULL)) OR (EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=a AND f.status::text='verified') AND ((jwt->>'aal') IS DISTINCT FROM 'aal2' OR sess.aal::text IS DISTINCT FROM 'aal2')) OR NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(a),false) THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501';END IF;
 RETURN a;
END $f$;
REVOKE ALL ON FUNCTION ravdic_legacy_envelope_private.assert_owner(uuid) FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA ravdic_legacy_envelope_private TO authenticated;
GRANT EXECUTE ON FUNCTION ravdic_legacy_envelope_private.assert_owner(uuid) TO authenticated;
-- The caller's existing row-level policies continue to apply to every user-content table.
CREATE FUNCTION public.ai_legacy_chat_envelope_v2(p_expected uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
DECLARE u uuid:=ravdic_legacy_envelope_private.assert_owner(p_expected); c public.ai_chats%ROWTYPE; m public.ai_messages%ROWTYPE; a jsonb; x jsonb; total bigint; n bigint; path text; size numeric; mime text; out jsonb;
BEGIN
 IF u IS NULL OR u IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'account changed' USING ERRCODE='42501'; END IF;
 SELECT * INTO c FROM public.ai_chats WHERE id=p_chat AND user_id=u;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found'); END IF;
 IF length(c.title)>200 OR length(btrim(c.title))=0 OR length(c.model)>120 OR length(btrim(c.model))=0 THEN RETURN jsonb_build_object('state','unsupported_content'); END IF;
 SELECT count(*),coalesce(sum(octet_length(content)::bigint+octet_length(attachments::text)+octet_length(citations::text)),0) INTO n,total FROM public.ai_messages WHERE chat_id=c.id;
 IF n>500 OR total>1000000 THEN RETURN jsonb_build_object('state','restore_limit'); END IF;
 IF n=0 THEN RETURN jsonb_build_object('state','unsupported_content'); END IF;
 FOR m IN SELECT * FROM public.ai_messages WHERE chat_id=c.id ORDER BY created_at,id LOOP
  IF m.role NOT IN ('user','assistant') OR length(m.content)>100000 OR length(btrim(m.content))=0 OR jsonb_typeof(m.attachments) IS DISTINCT FROM 'array' OR jsonb_typeof(m.citations) IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('state','unsupported_content'); END IF;
  IF jsonb_array_length(m.attachments)>4 OR jsonb_array_length(m.citations)>60 OR (m.role<>'user' AND jsonb_array_length(m.attachments)>0) THEN RETURN jsonb_build_object('state','unsupported_content'); END IF;
  total:=0;
  FOR a IN SELECT value FROM jsonb_array_elements(m.attachments) LOOP
   IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR jsonb_typeof(a->'path') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'mime') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'size') IS DISTINCT FROM 'number' THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   path:=a->>'path'; mime:=a->>'mime'; size:=(a->>'size')::numeric;
   IF length(a->>'name') NOT BETWEEN 1 AND 255 OR length(mime) NOT BETWEEN 1 AND 150 OR size<>trunc(size) OR size NOT BETWEEN 1 AND 10485760 OR array_length(string_to_array(path,'/'),1) IS DISTINCT FROM 4 OR split_part(path,'/',1) IS DISTINCT FROM u::text OR split_part(path,'/',2)<>'chat' OR split_part(path,'/',3) IS DISTINCT FROM c.id::text OR split_part(path,'/',4) IN ('','.','..') THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=path AND o.metadata->>'mimetype'=mime AND CASE WHEN o.metadata->>'size' ~ '^[0-9]{1,8}$' THEN (o.metadata->>'size')::numeric=size ELSE false END) THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   total:=total+size::bigint;
  END LOOP;
  IF total>20971520 OR (SELECT count(DISTINCT value->>'path') FROM jsonb_array_elements(m.attachments))<>jsonb_array_length(m.attachments) THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
  IF m.research_job_id IS NULL THEN
   IF jsonb_array_length(m.citations)>0 THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
  ELSE
   IF NOT EXISTS(SELECT 1 FROM public.research_jobs j WHERE j.id=m.research_job_id AND j.chat_id=c.id AND j.user_id=u) THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   FOR x IN SELECT value FROM jsonb_array_elements(m.citations) LOOP
    IF jsonb_typeof(x) IS DISTINCT FROM 'object' OR NOT EXISTS(SELECT 1 FROM public.research_sources s WHERE s.job_id=m.research_job_id AND s.id::text=x->>'source_id' AND s.url=x->>'url' AND s.label=x->>'label') THEN RETURN jsonb_build_object('state','reference_conflict'); END IF;
   END LOOP;
  END IF;
 END LOOP;
 SELECT jsonb_build_object('state','ready','version',2,'readOnly',true,'chat',jsonb_build_object('id',c.id,'title',c.title,'model',c.model,'created_at',c.created_at,'updated_at',c.updated_at),'messages',jsonb_agg(jsonb_build_object('id',m2.id,'chat_id',m2.chat_id,'role',m2.role,'content',m2.content,'created_at',m2.created_at,'attachments',m2.attachments,'research_job_id',m2.research_job_id,'citations',m2.citations) ORDER BY m2.created_at,m2.id)) INTO out FROM public.ai_messages m2 WHERE m2.chat_id=c.id;
 IF octet_length(out::text)>1000000 THEN RETURN jsonb_build_object('state','restore_limit'); END IF;
 RETURN out;
END $f$;
REVOKE ALL ON FUNCTION public.ai_legacy_chat_envelope_v2(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ai_legacy_chat_envelope_v2(uuid,uuid) TO authenticated;
-- Keyset metadata listing only; exact same strict owner gate and existing RLS.
CREATE FUNCTION public.ai_legacy_chat_list_v2(p_expected uuid,p_after uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
DECLARE u uuid:=ravdic_legacy_envelope_private.assert_owner(p_expected);rows jsonb;next_id uuid;n int;bad boolean;
BEGIN
 SELECT count(*)::int,coalesce(bool_or(length(title)>200 OR length(btrim(title))=0 OR length(model)>120 OR length(btrim(model))=0),false) INTO n,bad FROM (
  SELECT id,title,model FROM public.ai_chats WHERE user_id=u AND (p_after IS NULL OR id>p_after) ORDER BY id LIMIT 21
 ) c;
 IF bad THEN RETURN jsonb_build_object('state','unsupported_metadata');END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id),'[]'::jsonb) INTO rows FROM (
  SELECT id,title,model,created_at,updated_at FROM public.ai_chats WHERE user_id=u AND (p_after IS NULL OR id>p_after) ORDER BY id LIMIT 20
 ) c;
 IF n>20 THEN next_id:=(rows->19->>'id')::uuid;END IF;
 RETURN jsonb_build_object('state','ready','rows',rows,'next_after',next_id);
END $f$;
REVOKE ALL ON FUNCTION public.ai_legacy_chat_list_v2(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ai_legacy_chat_list_v2(uuid,uuid) TO authenticated;
COMMIT;
