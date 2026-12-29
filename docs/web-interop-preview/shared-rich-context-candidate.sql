-- PRODUCTION-SHAPED DRAFT only. Rich historical references; no new upload/search yet.
BEGIN;
CREATE FUNCTION ravdic_shared_route_private.verify_rich_history_message(p_owner uuid,p_chat uuid,p_message uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE m public.ai_messages%ROWTYPE;a jsonb;x jsonb;path text;ext text;mime text;size numeric;total bigint:=0;prefix text:=p_owner::text||'/chat/'||p_chat::text||'/';
BEGIN
 SELECT ml.* INTO m FROM public.ai_messages ml JOIN public.ai_chats c ON c.id=ml.chat_id WHERE ml.id=p_message AND ml.chat_id=p_chat AND c.user_id=p_owner;
 IF NOT FOUND OR jsonb_typeof(m.attachments) IS DISTINCT FROM 'array' OR jsonb_typeof(m.citations) IS DISTINCT FROM 'array' THEN RETURN false;END IF;
 IF jsonb_array_length(m.attachments)>4 OR jsonb_array_length(m.citations)>60 OR (m.role<>'user' AND jsonb_array_length(m.attachments)>0) THEN RETURN false;END IF;
 FOR a IN SELECT value FROM jsonb_array_elements(m.attachments) LOOP
  IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR jsonb_typeof(a->'path') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'mime') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'size') IS DISTINCT FROM 'number' THEN RETURN false;END IF;
  path:=a->>'path';mime:=a->>'mime';size:=(a->>'size')::numeric;ext:=lower(split_part(split_part(path,'/',4),'.',2));
  IF NOT ravdic_shared_route_private.safe_delete_path(p_owner,p_chat,path) OR left(path,length(prefix))<>prefix OR array_length(string_to_array(path,'/'),1)<>4 OR split_part(path,'/',4)!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpe?g|webp|gif|pdf|txt|csv|docx|xlsx|pptx)$' OR length(btrim(a->>'name')) NOT BETWEEN 1 AND 255 OR length(a->>'name')>255 OR size<>trunc(size) OR size NOT BETWEEN 1 AND 10485760 THEN RETURN false;END IF;
  IF mime IS DISTINCT FROM (CASE ext WHEN 'png' THEN 'image/png' WHEN 'jpg' THEN 'image/jpeg' WHEN 'jpeg' THEN 'image/jpeg' WHEN 'webp' THEN 'image/webp' WHEN 'gif' THEN 'image/gif' WHEN 'pdf' THEN 'application/pdf' WHEN 'txt' THEN 'text/plain' WHEN 'csv' THEN 'text/csv' WHEN 'docx' THEN 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' WHEN 'xlsx' THEN 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' WHEN 'pptx' THEN 'application/vnd.openxmlformats-officedocument.presentationml.presentation' END) THEN RETURN false;END IF;
  IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=path AND o.archived_at IS NULL AND NOT coalesce(o.is_delete_marker,false) AND o.metadata->>'mimetype'=mime AND CASE WHEN o.metadata->>'size' ~ '^[0-9]{1,8}$' THEN (o.metadata->>'size')::numeric=size ELSE false END) THEN RETURN false;END IF;
  total:=total+size::bigint;
 END LOOP;
 IF total>20971520 OR (SELECT count(DISTINCT value->>'path') FROM jsonb_array_elements(m.attachments))<>jsonb_array_length(m.attachments) THEN RETURN false;END IF;
 IF m.research_job_id IS NULL THEN IF jsonb_array_length(m.citations)>0 THEN RETURN false;END IF;
 ELSE
  IF NOT EXISTS(SELECT 1 FROM public.research_jobs j WHERE j.id=m.research_job_id AND j.chat_id=p_chat AND j.user_id=p_owner) THEN RETURN false;END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(m.citations) LOOP
   IF jsonb_typeof(x) IS DISTINCT FROM 'object' OR NOT EXISTS(SELECT 1 FROM public.research_sources rs WHERE rs.job_id=m.research_job_id AND rs.id::text=x->>'source_id' AND rs.url=x->>'url' AND rs.label=x->>'label') THEN RETURN false;END IF;
  END LOOP;
 END IF;
 RETURN true;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.verify_rich_history_message(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.verify_rich_history_message(uuid,uuid,uuid) TO ravdic_shared_writer,ravdic_shared_settler;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.context_window(p_owner uuid,p_chat uuid,p_last uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE contents jsonb;good boolean;size bigint;n bigint;file_bytes bigint;
BEGIN
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'role',role,'content',content,'attachments',attachments,'research_job_id',research_job_id,'citations',citations) ORDER BY created_at,id),'[]'),coalesce(bool_and(role IN('user','assistant') AND octet_length(content) BETWEEN 1 AND 12000 AND length(btrim(content))>0 AND ravdic_shared_route_private.verify_rich_history_message(p_owner,p_chat,id)),false),coalesce(sum(octet_length(content)),0)
 INTO contents,good,size FROM (
  SELECT m.* FROM public.ai_messages m JOIN public.ai_chats c ON c.id=m.chat_id
  WHERE c.id=p_chat AND c.user_id=p_owner ORDER BY m.created_at DESC,m.id DESC LIMIT 40
 ) recent;
 IF NOT good OR size>60000 OR jsonb_array_length(contents)=0 OR contents->-1->>'id' IS DISTINCT FROM p_last::text OR contents->-1->>'role' IS DISTINCT FROM 'user' THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 SELECT count(*),coalesce(sum(bytes),0) INTO n,file_bytes FROM (
  SELECT DISTINCT a->>'path' AS path,(a->>'size')::bigint AS bytes FROM jsonb_array_elements(contents) m CROSS JOIN LATERAL jsonb_array_elements(m->'attachments') a
 ) unique_files;
 IF n>8 OR file_bytes>20971520 THEN RETURN jsonb_build_object('state','unsupported_context');END IF;
 RETURN jsonb_build_object('state','ready','messages',contents);
END $f$;
COMMIT;
