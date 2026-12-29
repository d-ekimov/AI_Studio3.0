-- PRODUCTION-SHAPED DRAFT only. No live storage or database operation.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN delete_ready boolean NOT NULL DEFAULT false;
CREATE ROLE ravdic_shared_deleter NOLOGIN NOINHERIT NOBYPASSRLS;
CREATE OR REPLACE FUNCTION ravdic_shared_route_private.fence_legacy_rows() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 -- No new executor receives table access in this draft; no caller-controlled flags.
 IF current_user IN ('ravdic_shared_writer','ravdic_shared_settler','ravdic_shared_deleter') THEN
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
 END IF;
 IF TG_TABLE_SCHEMA<>'public' THEN RAISE EXCEPTION 'Invalid history fence relation'; END IF;
 IF TG_TABLE_NAME IN ('ai_chats','ai_mobile_chat_records') THEN
  IF TG_OP<>'INSERT' THEN PERFORM ravdic_shared_route_private.assert_owner_write(OLD.user_id); END IF;
  IF TG_OP<>'DELETE' THEN PERFORM ravdic_shared_route_private.assert_owner_write(NEW.user_id); END IF;
 ELSIF TG_TABLE_NAME='ai_messages' THEN
  IF TG_OP<>'INSERT' THEN PERFORM ravdic_shared_route_private.assert_chat_write(OLD.chat_id); END IF;
  IF TG_OP<>'DELETE' THEN PERFORM ravdic_shared_route_private.assert_chat_write(NEW.chat_id); END IF;
 ELSIF TG_TABLE_NAME='research_jobs' THEN
  -- Only ordinary-chat bindings; independent multi-ИИ is not switched here.
  IF TG_OP<>'INSERT' AND OLD.chat_id IS NOT NULL THEN PERFORM ravdic_shared_route_private.assert_owner_write(OLD.user_id); END IF;
  IF TG_OP<>'DELETE' AND NEW.chat_id IS NOT NULL THEN PERFORM ravdic_shared_route_private.assert_owner_write(NEW.user_id); END IF;
 ELSE RAISE EXCEPTION 'Invalid history fence relation';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $f$;


CREATE TABLE ravdic_shared_route_private.delete_tickets(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,chat_id uuid NOT NULL,request_id uuid NOT NULL,ticket uuid NOT NULL UNIQUE,
 revision bigint NOT NULL,state text NOT NULL CHECK(state IN('deleting','deleted')),PRIMARY KEY(user_id,chat_id),UNIQUE(user_id,request_id)
);
CREATE TABLE ravdic_shared_route_private.delete_objects(
 user_id uuid NOT NULL,ticket uuid NOT NULL REFERENCES ravdic_shared_route_private.delete_tickets(ticket) ON DELETE CASCADE,path text NOT NULL,object_id uuid,object_version text,
 state text NOT NULL CHECK(state IN('pending','gone')),PRIMARY KEY(ticket,path)
);
CREATE TABLE ravdic_shared_route_private.retired_requests(user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,request_id uuid NOT NULL,chat_id uuid NOT NULL,PRIMARY KEY(user_id,request_id));
CREATE TABLE ravdic_shared_route_private.retired_research_calls(user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,call_id uuid PRIMARY KEY);
ALTER TABLE ravdic_shared_route_private.delete_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.delete_objects ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.retired_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.retired_research_calls ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.delete_tickets,ravdic_shared_route_private.delete_objects,ravdic_shared_route_private.retired_requests,ravdic_shared_route_private.retired_research_calls FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_deleter;
GRANT USAGE ON SCHEMA public,ravdic_shared_route_private TO ravdic_shared_deleter;
GRANT SELECT,INSERT ON ravdic_shared_route_private.delete_tickets,ravdic_shared_route_private.delete_objects TO ravdic_shared_writer;
GRANT SELECT,UPDATE ON ravdic_shared_route_private.delete_tickets,ravdic_shared_route_private.delete_objects TO ravdic_shared_deleter;
GRANT DELETE ON ravdic_shared_route_private.delete_objects TO ravdic_shared_deleter;
GRANT SELECT,INSERT ON ravdic_shared_route_private.retired_requests,ravdic_shared_route_private.retired_research_calls TO ravdic_shared_deleter;
GRANT SELECT,DELETE ON ravdic_shared_route_private.turns,ravdic_shared_route_private.metadata_receipts TO ravdic_shared_deleter;
GRANT SELECT,UPDATE ON ravdic_shared_route_private.heads TO ravdic_shared_deleter;
GRANT SELECT,DELETE ON public.ai_chats,public.ai_messages,public.research_jobs TO ravdic_shared_deleter;
GRANT SELECT ON public.research_calls TO ravdic_shared_deleter;
GRANT UPDATE(job_id,result,usage,step_key) ON public.research_calls TO ravdic_shared_deleter;
CREATE FUNCTION ravdic_shared_route_private.delete_owner() RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $f$
BEGIN IF current_user<>'ravdic_shared_deleter' THEN RETURN NULL;END IF;
 RETURN nullif(current_setting('ravdic.shared_delete_owner',true),'')::uuid;END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.delete_owner() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.delete_owner() TO ravdic_shared_deleter;
CREATE POLICY shared_delete_ticket_client ON ravdic_shared_route_private.delete_tickets TO ravdic_shared_writer USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY shared_delete_objects_client ON ravdic_shared_route_private.delete_objects TO ravdic_shared_writer USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY shared_delete_ticket_service ON ravdic_shared_route_private.delete_tickets TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner()) WITH CHECK(user_id=ravdic_shared_route_private.delete_owner());
CREATE POLICY shared_delete_objects_service ON ravdic_shared_route_private.delete_objects TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner()) WITH CHECK(user_id=ravdic_shared_route_private.delete_owner());
CREATE POLICY shared_delete_retired_requests ON ravdic_shared_route_private.retired_requests TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner()) WITH CHECK(user_id=ravdic_shared_route_private.delete_owner());
CREATE POLICY shared_delete_retired_research ON ravdic_shared_route_private.retired_research_calls TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner()) WITH CHECK(user_id=ravdic_shared_route_private.delete_owner());
CREATE POLICY shared_delete_turns ON ravdic_shared_route_private.turns TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner());
CREATE POLICY shared_delete_receipts ON ravdic_shared_route_private.metadata_receipts TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner());
CREATE POLICY shared_delete_heads ON ravdic_shared_route_private.heads TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner()) WITH CHECK(user_id=ravdic_shared_route_private.delete_owner());
CREATE POLICY shared_delete_chats ON public.ai_chats TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner());
CREATE POLICY shared_delete_messages ON public.ai_messages TO ravdic_shared_deleter USING(EXISTS(SELECT 1 FROM public.ai_chats c WHERE c.id=chat_id AND c.user_id=ravdic_shared_route_private.delete_owner()));
CREATE POLICY shared_delete_research_jobs ON public.research_jobs TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner());
CREATE POLICY shared_delete_research_calls ON public.research_calls TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner()) WITH CHECK(user_id=ravdic_shared_route_private.delete_owner());
CREATE FUNCTION ravdic_shared_route_private.assert_delete_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;
BEGIN u:=ravdic_shared_route_private.assert_metadata_owner(p_expected);
 SELECT delete_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready THEN RAISE EXCEPTION 'Shared deletion unavailable' USING ERRCODE='42501';END IF;RETURN u;END $f$;
CREATE FUNCTION ravdic_shared_route_private.delete_dependencies(p_owner uuid,p_chat uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN 'turn_pending';END IF;
 IF EXISTS(SELECT 1 FROM public.research_jobs WHERE chat_id=p_chat AND (user_id<>p_owner OR status IN('queued','running','unknown'))) OR EXISTS(SELECT 1 FROM public.research_calls c JOIN public.research_jobs j ON j.id=c.job_id WHERE j.chat_id=p_chat AND (j.user_id<>p_owner OR c.user_id<>p_owner OR c.status IN('requested','unknown'))) THEN RETURN 'research_pending';END IF;
 IF EXISTS(SELECT 1 FROM public.research_jobs j JOIN public.ai_messages m ON m.research_job_id=j.id WHERE j.chat_id=p_chat AND m.chat_id<>p_chat) OR EXISTS(SELECT 1 FROM public.research_jobs j JOIN public.multi_ai_messages m ON m.research_job_id=j.id WHERE j.chat_id=p_chat) THEN RETURN 'reference_conflict';END IF;
 RETURN 'ready';
END $f$;
CREATE FUNCTION ravdic_shared_route_private.safe_delete_path(p_owner uuid,p_chat uuid,p_path text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT p_path IS NOT NULL AND length(p_path) BETWEEN 1 AND 1024 AND left(p_path,length(p_owner::text||'/chat/'||p_chat::text||'/'))=p_owner::text||'/chat/'||p_chat::text||'/' AND NOT EXISTS(SELECT 1 FROM unnest(string_to_array(p_path,'/')) s WHERE s IN('','.','..'))
$f$;
CREATE FUNCTION ravdic_shared_route_private.bucket_unversioned() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM storage.buckets WHERE id='chat-attachments' AND public IS FALSE AND versioning_status='DISABLED')
$f$;
CREATE FUNCTION ravdic_shared_route_private.delete_snapshot(p_owner uuid,p_chat uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE prefix text:=p_owner::text||'/chat/'||p_chat::text||'/';paths jsonb; n bigint;
BEGIN
 IF NOT ravdic_shared_route_private.bucket_unversioned() THEN RETURN jsonb_build_object('state','bucket_conflict');END IF;
 IF EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND left(name,length(prefix))=prefix AND (is_versioned OR archived_at IS NOT NULL OR is_delete_marker OR NOT ravdic_shared_route_private.safe_delete_path(p_owner,p_chat,name))) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF EXISTS(SELECT 1 FROM public.ai_messages WHERE chat_id=p_chat AND jsonb_typeof(attachments) IS DISTINCT FROM 'array') THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 IF EXISTS(SELECT 1 FROM public.ai_messages m CROSS JOIN LATERAL jsonb_array_elements(m.attachments) a WHERE m.chat_id=p_chat AND (jsonb_typeof(a->'path') IS DISTINCT FROM 'string' OR NOT ravdic_shared_route_private.safe_delete_path(p_owner,p_chat,a->>'path'))) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 SELECT count(*),coalesce(jsonb_agg(jsonb_build_object('path',p.path,'object_id',o.id,'version',o.version) ORDER BY p.path),'[]') INTO n,paths FROM (
  SELECT name AS path FROM storage.objects WHERE bucket_id='chat-attachments' AND left(name,length(prefix))=prefix
  UNION SELECT a->>'path' FROM public.ai_messages m CROSS JOIN LATERAL jsonb_array_elements(m.attachments) a WHERE m.chat_id=p_chat
 ) p LEFT JOIN storage.objects o ON o.bucket_id='chat-attachments' AND o.name=p.path;
 IF n>1000 THEN RETURN jsonb_build_object('state','capacity');END IF;
 RETURN jsonb_build_object('state','ready','paths',paths);
END $f$;
CREATE FUNCTION ravdic_shared_route_private.current_delete_object(p_owner uuid,p_chat uuid,p_path text,p_id uuid,p_version text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE o storage.objects%ROWTYPE;
BEGIN
 IF NOT ravdic_shared_route_private.bucket_unversioned() OR NOT ravdic_shared_route_private.safe_delete_path(p_owner,p_chat,p_path) THEN RETURN 'conflict';END IF;
 SELECT * INTO o FROM storage.objects WHERE bucket_id='chat-attachments' AND name=p_path;
 IF NOT FOUND THEN RETURN 'absent';END IF;
 IF o.id IS DISTINCT FROM p_id OR o.version IS DISTINCT FROM p_version OR o.is_versioned OR o.archived_at IS NOT NULL OR o.is_delete_marker THEN RETURN 'conflict';END IF;
 RETURN 'present';
END $f$;
CREATE FUNCTION ravdic_shared_route_private.delete_storage_remaining(p_owner uuid,p_chat uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT NOT ravdic_shared_route_private.bucket_unversioned() OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND left(name,length(p_owner::text||'/chat/'||p_chat::text||'/'))=p_owner::text||'/chat/'||p_chat::text||'/')
$f$;
CREATE FUNCTION ravdic_shared_route_private.assert_research_call_write(p_id uuid,p_job uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE own uuid;
BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.retired_research_calls WHERE call_id=p_id) THEN RAISE EXCEPTION 'Deleted research receipt' USING ERRCODE='42501';END IF;
 SELECT user_id INTO own FROM public.research_jobs WHERE id=p_job AND chat_id IS NOT NULL;
 IF ravdic_shared_route_private.is_sealed(own) THEN RAISE EXCEPTION 'Shared research requires current route' USING ERRCODE='42501';END IF;
END $f$;
CREATE FUNCTION ravdic_shared_route_private.fence_research_call() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF current_user<>'ravdic_shared_deleter' THEN
  IF TG_OP<>'INSERT' THEN PERFORM ravdic_shared_route_private.assert_research_call_write(OLD.id,OLD.job_id);END IF;
  IF TG_OP<>'DELETE' THEN PERFORM ravdic_shared_route_private.assert_research_call_write(NEW.id,NEW.job_id);END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $f$;
CREATE TRIGGER ravdic_shared_research_call_fence BEFORE INSERT OR UPDATE OR DELETE ON public.research_calls FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.fence_research_call();
CREATE FUNCTION ravdic_shared_route_private.reject_retired_request() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.retired_requests WHERE user_id=NEW.user_id AND request_id=NEW.request_id) THEN RAISE EXCEPTION 'Deleted request cannot be reused' USING ERRCODE='42501';END IF;RETURN NEW;END $f$;
CREATE TRIGGER ravdic_shared_no_replay_metadata BEFORE INSERT ON ravdic_shared_route_private.metadata_receipts FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.reject_retired_request();
CREATE TRIGGER ravdic_shared_no_replay_turn BEFORE INSERT ON ravdic_shared_route_private.turns FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.reject_retired_request();
REVOKE ALL ON FUNCTION ravdic_shared_route_private.assert_delete_owner(uuid),ravdic_shared_route_private.delete_dependencies(uuid,uuid),ravdic_shared_route_private.safe_delete_path(uuid,uuid,text),ravdic_shared_route_private.bucket_unversioned(),ravdic_shared_route_private.delete_snapshot(uuid,uuid),ravdic_shared_route_private.current_delete_object(uuid,uuid,text,uuid,text),ravdic_shared_route_private.delete_storage_remaining(uuid,uuid),ravdic_shared_route_private.assert_research_call_write(uuid,uuid),ravdic_shared_route_private.fence_research_call(),ravdic_shared_route_private.reject_retired_request() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_delete_owner(uuid),ravdic_shared_route_private.delete_dependencies(uuid,uuid),ravdic_shared_route_private.delete_snapshot(uuid,uuid) TO ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.delete_dependencies(uuid,uuid),ravdic_shared_route_private.current_delete_object(uuid,uuid,text,uuid,text),ravdic_shared_route_private.delete_storage_remaining(uuid,uuid) TO ravdic_shared_deleter;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_research_call_write(uuid,uuid),ravdic_shared_route_private.fence_research_call() TO authenticated,service_role;
CREATE FUNCTION public.ai_shared_delete_prepare_v2(p_expected uuid,p_chat uuid,p_request uuid,p_revision bigint,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;t ravdic_shared_route_private.delete_tickets%ROWTYPE; dep text;snap jsonb;item jsonb;tid uuid;nr bigint;
BEGIN u:=ravdic_shared_route_private.assert_delete_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_chat IS NULL OR p_request IS NULL OR p_revision IS NULL OR p_revision<1 THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 h:=ravdic_shared_route_private.ensure_head(u,p_chat);
 IF h.chat_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT * INTO t FROM ravdic_shared_route_private.delete_tickets WHERE user_id=u AND chat_id=p_chat;
 IF FOUND THEN RETURN jsonb_build_object('state',t.state,'ticket',t.ticket,'revision',t.revision);END IF;
 IF h.state<>'active' OR h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 dep:=ravdic_shared_route_private.delete_dependencies(u,p_chat);IF dep<>'ready' THEN RETURN jsonb_build_object('state',dep);END IF;
 snap:=ravdic_shared_route_private.delete_snapshot(u,p_chat);IF snap->>'state'<>'ready' THEN RETURN jsonb_build_object('state',snap->>'state');END IF;
 tid:=gen_random_uuid();nr:=h.revision+1;
 INSERT INTO ravdic_shared_route_private.delete_tickets VALUES(u,p_chat,p_request,tid,nr,'deleting');
 FOR item IN SELECT value FROM jsonb_array_elements(snap->'paths') LOOP
  INSERT INTO ravdic_shared_route_private.delete_objects VALUES(u,tid,item->>'path',(item->>'object_id')::uuid,item->>'version','pending');
 END LOOP;
 UPDATE ravdic_shared_route_private.heads SET state='deleting',revision=nr,updated_at=clock_timestamp() WHERE user_id=u AND chat_id=p_chat;
 RETURN jsonb_build_object('state','deleting','ticket',tid,'revision',nr,'objects',jsonb_array_length(snap->'paths'));
END $f$;
CREATE FUNCTION public.ai_shared_delete_plan_v2(p_owner uuid,p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.delete_tickets%ROWTYPE; paths jsonb;
BEGIN
 PERFORM set_config('ravdic.shared_delete_owner',p_owner::text,true);
 SELECT * INTO t FROM ravdic_shared_route_private.delete_tickets WHERE user_id=p_owner AND ticket=p_ticket;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='deleted' THEN RETURN jsonb_build_object('state','deleted','revision',t.revision);END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('path',path,'state',ravdic_shared_route_private.current_delete_object(p_owner,t.chat_id,path,object_id,object_version)) ORDER BY path),'[]') INTO paths FROM (SELECT * FROM ravdic_shared_route_private.delete_objects WHERE user_id=p_owner AND ticket=p_ticket AND state='pending' ORDER BY path LIMIT 20) pending;
 RETURN jsonb_build_object('state','deleting','chat_id',t.chat_id,'paths',paths);
END $f$;
CREATE FUNCTION public.ai_shared_delete_ack_v2(p_owner uuid,p_ticket uuid,p_path text,p_absent boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.delete_tickets%ROWTYPE;o ravdic_shared_route_private.delete_objects%ROWTYPE;
BEGIN
 IF p_absent IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','not_verified');END IF;
 PERFORM set_config('ravdic.shared_delete_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.delete_tickets WHERE user_id=p_owner AND ticket=p_ticket FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='deleted' THEN RETURN jsonb_build_object('state','deleted');END IF;
 SELECT * INTO o FROM ravdic_shared_route_private.delete_objects WHERE user_id=p_owner AND ticket=p_ticket AND path=p_path FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF ravdic_shared_route_private.current_delete_object(p_owner,t.chat_id,o.path,o.object_id,o.object_version)<>'absent' THEN RETURN jsonb_build_object('state','not_verified');END IF;
 UPDATE ravdic_shared_route_private.delete_objects SET state='gone' WHERE user_id=p_owner AND ticket=p_ticket AND path=p_path;
 RETURN jsonb_build_object('state','gone');
END $f$;
CREATE FUNCTION public.ai_shared_delete_finalize_v2(p_owner uuid,p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE t ravdic_shared_route_private.delete_tickets%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;dep text;nr bigint;
BEGIN
 PERFORM set_config('ravdic.shared_delete_owner',p_owner::text,true);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO t FROM ravdic_shared_route_private.delete_tickets WHERE user_id=p_owner AND ticket=p_ticket FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF t.state='deleted' THEN RETURN jsonb_build_object('state','deleted','revision',t.revision);END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=t.chat_id FOR UPDATE;
 IF h.state IS DISTINCT FROM 'deleting' OR h.revision IS DISTINCT FROM t.revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.delete_objects WHERE user_id=p_owner AND ticket=p_ticket AND state<>'gone') OR ravdic_shared_route_private.delete_storage_remaining(p_owner,t.chat_id) THEN RETURN jsonb_build_object('state','attachments_remaining');END IF;
 dep:=ravdic_shared_route_private.delete_dependencies(p_owner,t.chat_id);IF dep<>'ready' THEN RETURN jsonb_build_object('state',dep);END IF;
 -- Retain minimal IDs only to prevent replays. Paid research accounting values/status stay, result/usage/query-derived key are erased.
 INSERT INTO ravdic_shared_route_private.retired_requests(user_id,request_id,chat_id)
 SELECT p_owner,request_id,t.chat_id FROM (SELECT request_id FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=t.chat_id UNION SELECT request_id FROM ravdic_shared_route_private.metadata_receipts WHERE user_id=p_owner AND chat_id=t.chat_id) requests ON CONFLICT DO NOTHING;
 INSERT INTO ravdic_shared_route_private.retired_research_calls(user_id,call_id)
 SELECT p_owner,c.id FROM public.research_calls c JOIN public.research_jobs j ON j.id=c.job_id WHERE j.user_id=p_owner AND j.chat_id=t.chat_id AND c.user_id=p_owner ON CONFLICT DO NOTHING;
 UPDATE public.research_calls SET job_id=NULL,result=NULL,usage=NULL,step_key='deleted-history' WHERE user_id=p_owner AND job_id IN(SELECT id FROM public.research_jobs WHERE user_id=p_owner AND chat_id=t.chat_id);
 DELETE FROM public.ai_messages WHERE chat_id=t.chat_id;
 DELETE FROM public.research_jobs WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM public.ai_chats WHERE user_id=p_owner AND id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.metadata_receipts WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.delete_objects WHERE user_id=p_owner AND ticket=p_ticket;
 nr:=t.revision+1;UPDATE ravdic_shared_route_private.heads SET state='deleted',revision=nr,updated_at=clock_timestamp() WHERE user_id=p_owner AND chat_id=t.chat_id;
 UPDATE ravdic_shared_route_private.delete_tickets SET state='deleted',revision=nr WHERE user_id=p_owner AND ticket=p_ticket;
 RETURN jsonb_build_object('state','deleted','revision',nr);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_delete_prepare_v2(uuid,uuid,uuid,bigint,boolean),public.ai_shared_delete_plan_v2(uuid,uuid),public.ai_shared_delete_ack_v2(uuid,uuid,text,boolean),public.ai_shared_delete_finalize_v2(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_writer,ravdic_shared_deleter;
ALTER FUNCTION public.ai_shared_delete_prepare_v2(uuid,uuid,uuid,bigint,boolean) OWNER TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_delete_plan_v2(uuid,uuid) OWNER TO ravdic_shared_deleter;
ALTER FUNCTION public.ai_shared_delete_ack_v2(uuid,uuid,text,boolean) OWNER TO ravdic_shared_deleter;
ALTER FUNCTION public.ai_shared_delete_finalize_v2(uuid,uuid) OWNER TO ravdic_shared_deleter;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_writer,ravdic_shared_deleter;
GRANT EXECUTE ON FUNCTION public.ai_shared_delete_prepare_v2(uuid,uuid,uuid,bigint,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_delete_plan_v2(uuid,uuid),public.ai_shared_delete_ack_v2(uuid,uuid,text,boolean),public.ai_shared_delete_finalize_v2(uuid,uuid) TO service_role;
COMMIT;
