-- PRODUCTION-SHAPED DRAFT only. File bytes exclusively through Storage API, no live deployment.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN upload_ready boolean NOT NULL DEFAULT false;
ALTER TABLE ravdic_shared_route_private.turns ADD COLUMN upload_batch_id uuid;
CREATE TABLE ravdic_shared_route_private.upload_batches(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,chat_id uuid NOT NULL,request_id uuid NOT NULL,batch_id uuid NOT NULL UNIQUE,
 base_revision bigint NOT NULL,revision bigint NOT NULL,fingerprint bytea NOT NULL,state text NOT NULL CHECK(state IN('prepared','ready','consumed','cancelled')),
 PRIMARY KEY(user_id,request_id)
);
CREATE UNIQUE INDEX shared_upload_one_active ON ravdic_shared_route_private.upload_batches(user_id,chat_id) WHERE state NOT IN('consumed','cancelled');
CREATE TABLE ravdic_shared_route_private.upload_items(
 user_id uuid NOT NULL,batch_id uuid NOT NULL REFERENCES ravdic_shared_route_private.upload_batches(batch_id) ON DELETE CASCADE,item_id uuid NOT NULL,ordinal int NOT NULL,
 path text NOT NULL UNIQUE,name text NOT NULL,mime text NOT NULL,size bigint NOT NULL,sha text NOT NULL,
 state text NOT NULL CHECK(state IN('pending','claimed','unknown','received')),claim_id uuid,object_id uuid,object_version text,
 PRIMARY KEY(batch_id,item_id),UNIQUE(batch_id,ordinal)
);
ALTER TABLE ravdic_shared_route_private.upload_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_shared_route_private.upload_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.upload_batches,ravdic_shared_route_private.upload_items FROM PUBLIC,anon,authenticated,service_role,ravdic_shared_writer,ravdic_shared_settler,ravdic_shared_deleter;
GRANT SELECT,INSERT,UPDATE ON ravdic_shared_route_private.upload_batches TO ravdic_shared_writer;
GRANT SELECT,INSERT ON ravdic_shared_route_private.upload_items TO ravdic_shared_writer;
GRANT SELECT,DELETE ON ravdic_shared_route_private.upload_batches TO ravdic_shared_deleter;
CREATE POLICY shared_upload_batch_client ON ravdic_shared_route_private.upload_batches TO ravdic_shared_writer USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY shared_upload_item_client ON ravdic_shared_route_private.upload_items TO ravdic_shared_writer USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY shared_upload_batch_delete ON ravdic_shared_route_private.upload_batches TO ravdic_shared_deleter USING(user_id=ravdic_shared_route_private.delete_owner());
CREATE TRIGGER ravdic_shared_no_replay_upload BEFORE INSERT ON ravdic_shared_route_private.upload_batches FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.reject_retired_request();
CREATE FUNCTION ravdic_shared_route_private.assert_upload_owner(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;ready boolean;
BEGIN u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 SELECT upload_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.bucket_unversioned() THEN RAISE EXCEPTION 'Shared upload unavailable' USING ERRCODE='42501';END IF;RETURN u;END $f$;
CREATE FUNCTION ravdic_shared_route_private.upload_descriptor_valid(f jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $f$
DECLARE n numeric;ext text;mime text;
BEGIN
 IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(f))<>5 OR jsonb_typeof(f->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(f->'ext') IS DISTINCT FROM 'string' OR jsonb_typeof(f->'mime') IS DISTINCT FROM 'string' OR jsonb_typeof(f->'size') IS DISTINCT FROM 'number' OR jsonb_typeof(f->'sha256') IS DISTINCT FROM 'string' THEN RETURN false;END IF;
 ext:=f->>'ext';mime:=f->>'mime';n:=(f->>'size')::numeric;
 RETURN length(btrim(f->>'name')) BETWEEN 1 AND 255 AND length(f->>'name')<=255 AND n=trunc(n) AND n BETWEEN 1 AND 10485760 AND (f->>'sha256')~'^[0-9a-f]{64}$' AND mime IS NOT DISTINCT FROM (CASE ext WHEN 'png' THEN 'image/png' WHEN 'jpg' THEN 'image/jpeg' WHEN 'jpeg' THEN 'image/jpeg' WHEN 'webp' THEN 'image/webp' WHEN 'pdf' THEN 'application/pdf' WHEN 'txt' THEN 'text/plain' WHEN 'csv' THEN 'text/csv' WHEN 'docx' THEN 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' WHEN 'xlsx' THEN 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' WHEN 'pptx' THEN 'application/vnd.openxmlformats-officedocument.presentationml.presentation' END);
END $f$;
CREATE FUNCTION ravdic_shared_route_private.upload_batch_result(p_owner uuid,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.upload_batches%ROWTYPE;items jsonb;
BEGIN SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND batch_id=p_batch;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('item',item_id,'name',name,'mime',mime,'size',size,'state',state) ORDER BY ordinal),'[]') INTO items FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch;
 RETURN jsonb_build_object('state',b.state,'batch',b.batch_id,'revision',b.revision,'items',items);END $f$;
CREATE FUNCTION ravdic_shared_route_private.upload_object_matches(p_owner uuid,p_batch uuid,p_item uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE i ravdic_shared_route_private.upload_items%ROWTYPE;
BEGIN
 SELECT * INTO i FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;
 IF NOT FOUND OR i.state<>'received' OR NOT ravdic_shared_route_private.bucket_unversioned() THEN RETURN false;END IF;
 RETURN EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='chat-attachments' AND o.name=i.path AND o.id=i.object_id AND o.version IS NOT DISTINCT FROM i.object_version AND o.archived_at IS NULL AND NOT coalesce(o.is_delete_marker,false) AND o.metadata->>'mimetype'=i.mime AND CASE WHEN o.metadata->>'size'~'^[0-9]{1,8}$' THEN (o.metadata->>'size')::bigint=i.size ELSE false END);
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.assert_upload_owner(uuid),ravdic_shared_route_private.upload_descriptor_valid(jsonb),ravdic_shared_route_private.upload_batch_result(uuid,uuid),ravdic_shared_route_private.upload_object_matches(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.assert_upload_owner(uuid),ravdic_shared_route_private.upload_descriptor_valid(jsonb),ravdic_shared_route_private.upload_batch_result(uuid,uuid),ravdic_shared_route_private.upload_object_matches(uuid,uuid,uuid) TO ravdic_shared_writer;
CREATE OR REPLACE FUNCTION public.ai_shared_turn_prepare_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_response_length text DEFAULT 'long') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid; h ravdic_shared_route_private.heads%ROWTYPE;t ravdic_shared_route_private.turns%ROWTYPE;ctx jsonb;fp bytea;ts timestamptz;nr bigint;
BEGIN
 u:=ravdic_shared_route_private.assert_prepare_owner(p_expected);
 IF p_chat IS NULL OR p_request IS NULL OR p_message IS NULL OR p_revision IS NULL OR p_revision<1 OR p_model IS NULL OR length(btrim(p_model)) NOT BETWEEN 1 AND 120 OR length(p_model)>120 OR p_response_length IS NULL OR p_response_length NOT IN('short','medium','long') OR p_text IS NULL OR octet_length(p_text) NOT BETWEEN 1 AND 12000 OR length(btrim(p_text))=0 THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 fp:=sha256(convert_to(p_text,'UTF8'));h:=ravdic_shared_route_private.ensure_head(u,p_chat);
 IF h.chat_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF h.state<>'active' THEN RETURN jsonb_build_object('state',h.state,'revision',h.revision);END IF;
 SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN
  IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.response_length=p_response_length AND t.prompt_digest=fp THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;
  RETURN jsonb_build_object('state','request_conflict');
 END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending','revision',h.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_batches WHERE user_id=u AND chat_id=p_chat AND state NOT IN('consumed','cancelled')) THEN RETURN jsonb_build_object('state','upload_pending','revision',h.revision);END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 SELECT greatest(clock_timestamp(),coalesce(max(created_at)+interval '1 microsecond',clock_timestamp())) INTO ts FROM public.ai_messages WHERE chat_id=p_chat;
 nr:=h.revision+1;
 BEGIN
  INSERT INTO public.ai_messages(id,chat_id,role,content,created_at) VALUES(p_message,p_chat,'user',p_text,ts);
  ctx:=ravdic_shared_route_private.context_window(u,p_chat,p_message);
  IF ctx->>'state'<>'ready' THEN RAISE EXCEPTION 'Unsupported context' USING ERRCODE='P0002';END IF;
  UPDATE public.ai_chats SET model=p_model,updated_at=ts WHERE id=p_chat AND user_id=u;
  UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=ts WHERE user_id=u AND chat_id=p_chat;
  INSERT INTO ravdic_shared_route_private.turns(user_id,request_id,chat_id,user_message_id,assistant_message_id,model,response_length,base_revision,prepared_revision,prompt_digest,context_digest,state)
  VALUES(u,p_request,p_chat,p_message,gen_random_uuid(),p_model,p_response_length,p_revision,nr,fp,sha256(convert_to((ctx->'messages')::text,'UTF8')),'prepared');
 EXCEPTION WHEN no_data_found THEN RETURN jsonb_build_object('state','unsupported_context');WHEN unique_violation THEN RETURN jsonb_build_object('state','conflict');END;
 RETURN jsonb_build_object('state','prepared','revision',nr,'request',p_request);
END $f$;

CREATE OR REPLACE FUNCTION ravdic_shared_route_private.guard_pending_title() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF current_user<>'ravdic_shared_writer' OR NEW.title IS NOT DISTINCT FROM OLD.title THEN RETURN NEW;END IF;
 IF (EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=OLD.user_id AND chat_id=OLD.id AND state NOT IN('settled','cancelled')) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_batches WHERE user_id=OLD.user_id AND chat_id=OLD.id AND state NOT IN('consumed','cancelled'))) THEN RAISE EXCEPTION 'Shared turn pending' USING ERRCODE='40001';END IF;
 RETURN NEW;
END $f$;

CREATE OR REPLACE FUNCTION ravdic_shared_route_private.delete_dependencies(p_owner uuid,p_chat uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND chat_id=p_chat AND state NOT IN('consumed','cancelled')) THEN RETURN 'upload_pending';END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN 'turn_pending';END IF;
 IF EXISTS(SELECT 1 FROM public.research_jobs WHERE chat_id=p_chat AND (user_id<>p_owner OR status IN('queued','running','unknown'))) OR EXISTS(SELECT 1 FROM public.research_calls c JOIN public.research_jobs j ON j.id=c.job_id WHERE j.chat_id=p_chat AND (j.user_id<>p_owner OR c.user_id<>p_owner OR c.status IN('requested','unknown'))) THEN RETURN 'research_pending';END IF;
 IF EXISTS(SELECT 1 FROM public.research_jobs j JOIN public.ai_messages m ON m.research_job_id=j.id WHERE j.chat_id=p_chat AND m.chat_id<>p_chat) OR EXISTS(SELECT 1 FROM public.research_jobs j JOIN public.multi_ai_messages m ON m.research_job_id=j.id WHERE j.chat_id=p_chat) THEN RETURN 'reference_conflict';END IF;
 RETURN 'ready';
END $f$;

CREATE OR REPLACE FUNCTION public.ai_shared_delete_finalize_v2(p_owner uuid,p_ticket uuid) RETURNS jsonb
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
 SELECT p_owner,request_id,t.chat_id FROM (SELECT request_id FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=t.chat_id UNION SELECT request_id FROM ravdic_shared_route_private.metadata_receipts WHERE user_id=p_owner AND chat_id=t.chat_id UNION SELECT request_id FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND chat_id=t.chat_id) requests ON CONFLICT DO NOTHING;
 INSERT INTO ravdic_shared_route_private.retired_research_calls(user_id,call_id)
 SELECT p_owner,c.id FROM public.research_calls c JOIN public.research_jobs j ON j.id=c.job_id WHERE j.user_id=p_owner AND j.chat_id=t.chat_id AND c.user_id=p_owner ON CONFLICT DO NOTHING;
 UPDATE public.research_calls SET job_id=NULL,result=NULL,usage=NULL,step_key='deleted-history' WHERE user_id=p_owner AND job_id IN(SELECT id FROM public.research_jobs WHERE user_id=p_owner AND chat_id=t.chat_id);
 DELETE FROM public.ai_messages WHERE chat_id=t.chat_id;
 DELETE FROM public.research_jobs WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM public.ai_chats WHERE user_id=p_owner AND id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.turns WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.metadata_receipts WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND chat_id=t.chat_id;
 DELETE FROM ravdic_shared_route_private.delete_objects WHERE user_id=p_owner AND ticket=p_ticket;
 nr:=t.revision+1;UPDATE ravdic_shared_route_private.heads SET state='deleted',revision=nr,updated_at=clock_timestamp() WHERE user_id=p_owner AND chat_id=t.chat_id;
 UPDATE ravdic_shared_route_private.delete_tickets SET state='deleted',revision=nr WHERE user_id=p_owner AND ticket=p_ticket;
 RETURN jsonb_build_object('state','deleted','revision',nr);
END $f$;

CREATE FUNCTION public.ai_shared_upload_prepare_v2(p_expected uuid,p_chat uuid,p_request uuid,p_revision bigint,p_files jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;b ravdic_shared_route_private.upload_batches%ROWTYPE;f jsonb;fp bytea;bid uuid;iid uuid;nr bigint;ord int:=0;total bigint:=0;
BEGIN
 u:=ravdic_shared_route_private.assert_upload_owner(p_expected);
 IF p_chat IS NULL OR p_request IS NULL OR p_revision IS NULL OR p_revision<1 OR jsonb_typeof(p_files) IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF jsonb_array_length(p_files) NOT BETWEEN 1 AND 4 THEN RETURN jsonb_build_object('state','invalid');END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_files) LOOP IF NOT ravdic_shared_route_private.upload_descriptor_valid(f) THEN RETURN jsonb_build_object('state','invalid');END IF;total:=total+(f->>'size')::bigint;END LOOP;
 IF total>20971520 THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));h:=ravdic_shared_route_private.ensure_head(u,p_chat);
 IF h.chat_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF h.state<>'active' THEN RETURN jsonb_build_object('state',h.state);END IF;
 fp:=sha256(convert_to(p_files::text,'UTF8'));SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN IF b.chat_id=p_chat AND b.base_revision=p_revision AND b.fingerprint=fp THEN RETURN ravdic_shared_route_private.upload_batch_result(u,b.batch_id);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_batches WHERE user_id=u AND chat_id=p_chat AND state NOT IN('consumed','cancelled')) THEN RETURN jsonb_build_object('state','upload_pending');END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 nr:=h.revision+1;bid:=gen_random_uuid();INSERT INTO ravdic_shared_route_private.upload_batches VALUES(u,p_chat,p_request,bid,p_revision,nr,fp,'prepared');
 FOR f IN SELECT value FROM jsonb_array_elements(p_files) LOOP
  ord:=ord+1;iid:=gen_random_uuid();
  INSERT INTO ravdic_shared_route_private.upload_items(user_id,batch_id,item_id,ordinal,path,name,mime,size,sha,state) VALUES(u,bid,iid,ord,u::text||'/chat/'||p_chat::text||'/'||iid::text||'.'||(f->>'ext'),f->>'name',f->>'mime',(f->>'size')::bigint,f->>'sha256','pending');
 END LOOP;
 UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=clock_timestamp() WHERE user_id=u AND chat_id=p_chat;
 RETURN ravdic_shared_route_private.upload_batch_result(u,bid);
END $f$;
CREATE FUNCTION public.ai_shared_upload_status_v2(p_expected uuid,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;BEGIN u:=ravdic_shared_route_private.assert_upload_owner(p_expected);RETURN ravdic_shared_route_private.upload_batch_result(u,p_batch);END $f$;
CREATE FUNCTION public.ai_shared_upload_inspect_v2(p_owner uuid,p_session uuid,p_aal text,p_batch uuid,p_item uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE i ravdic_shared_route_private.upload_items%ROWTYPE;b ravdic_shared_route_private.upload_batches%ROWTYPE;ready boolean;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT upload_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;
 IF NOT ready OR NOT ravdic_shared_route_private.bucket_unversioned() THEN RETURN jsonb_build_object('state','denied');END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND batch_id=p_batch;
 SELECT * INTO i FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;
 IF i.item_id IS NULL OR b.batch_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.state NOT IN('prepared','ready') THEN RETURN jsonb_build_object('state',b.state);END IF;
 RETURN jsonb_build_object('state',i.state,'chat',b.chat_id,'path',i.path,'name',i.name,'mime',i.mime,'size',i.size,'sha256',i.sha,'claim',i.claim_id);
END $f$;
CREATE FUNCTION public.ai_shared_upload_claim_v2(p_owner uuid,p_session uuid,p_aal text,p_batch uuid,p_item uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.upload_batches%ROWTYPE;i ravdic_shared_route_private.upload_items%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;cl uuid;ready boolean;
BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 SELECT upload_ready INTO STRICT ready FROM ravdic_shared_route_private.control WHERE singleton FOR SHARE;IF NOT ready OR NOT ravdic_shared_route_private.bucket_unversioned() THEN RETURN jsonb_build_object('state','denied');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND batch_id=p_batch FOR UPDATE;
 SELECT * INTO i FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item FOR UPDATE;
 IF b.batch_id IS NULL OR i.item_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.state<>'prepared' THEN RETURN jsonb_build_object('state',b.state);END IF;
 IF i.state<>'pending' THEN RETURN jsonb_build_object('state',i.state);END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=p_owner AND chat_id=b.chat_id FOR UPDATE;
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM b.revision OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path) THEN RETURN jsonb_build_object('state','conflict');END IF;
 cl:=gen_random_uuid();UPDATE ravdic_shared_route_private.upload_items SET state='claimed',claim_id=cl WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;
 RETURN jsonb_build_object('state','admitted','claim',cl,'chat',b.chat_id,'path',i.path,'mime',i.mime,'size',i.size,'sha256',i.sha);
END $f$;
CREATE FUNCTION public.ai_shared_upload_ack_v2(p_owner uuid,p_batch uuid,p_item uuid,p_claim uuid,p_outcome text,p_sha text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE b ravdic_shared_route_private.upload_batches%ROWTYPE;i ravdic_shared_route_private.upload_items%ROWTYPE;o storage.objects%ROWTYPE;
BEGIN
 IF p_owner IS NULL OR p_claim IS NULL OR p_outcome IS NULL OR p_outcome NOT IN('received','unknown','not_sent') THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,117));
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=p_owner AND batch_id=p_batch FOR UPDATE;
 SELECT * INTO i FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item AND claim_id=p_claim FOR UPDATE;
 IF b.batch_id IS NULL OR i.item_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF i.state='received' THEN RETURN jsonb_build_object('state','received');END IF;
 IF b.state<>'prepared' OR i.state NOT IN('claimed','unknown') THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF p_outcome='unknown' THEN UPDATE ravdic_shared_route_private.upload_items SET state='unknown' WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;RETURN jsonb_build_object('state','unknown');END IF;
 IF p_outcome='not_sent' THEN
  IF i.state<>'claimed' OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path) THEN RETURN jsonb_build_object('state','unknown');END IF;
  UPDATE ravdic_shared_route_private.upload_items SET state='pending',claim_id=NULL WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;
  RETURN jsonb_build_object('state','pending');
 END IF;
 IF p_sha IS DISTINCT FROM i.sha OR NOT ravdic_shared_route_private.bucket_unversioned() THEN RETURN jsonb_build_object('state','not_verified');END IF;
 SELECT * INTO o FROM storage.objects WHERE bucket_id='chat-attachments' AND name=i.path AND archived_at IS NULL AND NOT coalesce(is_delete_marker,false) AND metadata->>'mimetype'=i.mime AND CASE WHEN metadata->>'size'~'^[0-9]{1,8}$' THEN (metadata->>'size')::bigint=i.size ELSE false END;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_verified');END IF;
 UPDATE ravdic_shared_route_private.upload_items SET state='received',object_id=o.id,object_version=o.version WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item;
 IF NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch AND state<>'received') THEN UPDATE ravdic_shared_route_private.upload_batches SET state='ready' WHERE user_id=p_owner AND batch_id=p_batch;END IF;
 RETURN jsonb_build_object('state','received');
END $f$;
CREATE FUNCTION public.ai_shared_turn_prepare_files_v2(p_expected uuid,p_chat uuid,p_request uuid,p_message uuid,p_revision bigint,p_model text,p_text text,p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;h ravdic_shared_route_private.heads%ROWTYPE;t ravdic_shared_route_private.turns%ROWTYPE;b ravdic_shared_route_private.upload_batches%ROWTYPE;ctx jsonb;files jsonb;fp bytea;ts timestamptz;nr bigint;
BEGIN
 u:=ravdic_shared_route_private.assert_upload_owner(p_expected);
 IF p_chat IS NULL OR p_request IS NULL OR p_message IS NULL OR p_batch IS NULL OR p_revision IS NULL OR p_revision<1 OR p_model IS NULL OR length(btrim(p_model)) NOT BETWEEN 1 AND 120 OR length(p_model)>120 OR p_text IS NULL OR octet_length(p_text) NOT BETWEEN 1 AND 12000 OR length(btrim(p_text))=0 THEN RETURN jsonb_build_object('state','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));h:=ravdic_shared_route_private.ensure_head(u,p_chat);
 IF h.chat_id IS NULL THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF h.state<>'active' THEN RETURN jsonb_build_object('state',h.state);END IF;
 fp:=sha256(convert_to(p_text,'UTF8'));SELECT * INTO t FROM ravdic_shared_route_private.turns WHERE user_id=u AND request_id=p_request;
 IF FOUND THEN IF t.chat_id=p_chat AND t.user_message_id=p_message AND t.base_revision=p_revision AND t.model=p_model AND t.prompt_digest=fp AND t.upload_batch_id=p_batch THEN RETURN jsonb_build_object('state',t.state,'revision',coalesce(t.settled_revision,t.prepared_revision),'request',p_request);END IF;RETURN jsonb_build_object('state','request_conflict');END IF;
 IF h.revision<>p_revision THEN RETURN jsonb_build_object('state','conflict','revision',h.revision);END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.turns WHERE user_id=u AND chat_id=p_chat AND state NOT IN('settled','cancelled')) THEN RETURN jsonb_build_object('state','turn_pending');END IF;
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=u AND chat_id=p_chat AND batch_id=p_batch FOR UPDATE;
 IF NOT FOUND OR b.state<>'ready' OR b.revision<>p_revision THEN RETURN jsonb_build_object('state','upload_pending');END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE user_id=u AND batch_id=p_batch AND NOT ravdic_shared_route_private.upload_object_matches(u,p_batch,item_id)) THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 SELECT jsonb_agg(jsonb_build_object('path',path,'name',name,'mime',mime,'size',size) ORDER BY ordinal) INTO files FROM ravdic_shared_route_private.upload_items WHERE user_id=u AND batch_id=p_batch;
 IF files IS NULL OR jsonb_array_length(files) NOT BETWEEN 1 AND 4 THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 SELECT greatest(clock_timestamp(),coalesce(max(created_at)+interval '1 microsecond',clock_timestamp())) INTO ts FROM public.ai_messages WHERE chat_id=p_chat;nr:=h.revision+1;
 BEGIN
  INSERT INTO public.ai_messages(id,chat_id,role,content,created_at,attachments) VALUES(p_message,p_chat,'user',p_text,ts,files);
  ctx:=ravdic_shared_route_private.context_window(u,p_chat,p_message);IF ctx->>'state'<>'ready' THEN RAISE EXCEPTION 'unsupported' USING ERRCODE='P0002';END IF;
  UPDATE public.ai_chats SET model=p_model,updated_at=ts WHERE id=p_chat AND user_id=u;
  UPDATE ravdic_shared_route_private.heads SET revision=nr,updated_at=ts WHERE user_id=u AND chat_id=p_chat;
  INSERT INTO ravdic_shared_route_private.turns(user_id,request_id,chat_id,user_message_id,assistant_message_id,model,response_length,base_revision,prepared_revision,prompt_digest,context_digest,state,upload_batch_id) VALUES(u,p_request,p_chat,p_message,gen_random_uuid(),p_model,'long',p_revision,nr,fp,sha256(convert_to((ctx->'messages')::text,'UTF8')),'prepared',p_batch);
  UPDATE ravdic_shared_route_private.upload_batches SET state='consumed' WHERE user_id=u AND batch_id=p_batch;
 EXCEPTION WHEN no_data_found THEN RETURN jsonb_build_object('state','unsupported_context');WHEN unique_violation THEN RETURN jsonb_build_object('state','conflict');END;
 RETURN jsonb_build_object('state','prepared','revision',nr,'request',p_request);
END $f$;
CREATE FUNCTION ravdic_shared_route_private.upload_batch_has_objects(p_owner uuid,p_batch uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items i JOIN storage.objects o ON o.bucket_id='chat-attachments' AND o.name=i.path WHERE i.user_id=p_owner AND i.batch_id=p_batch)
$f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.upload_batch_has_objects(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_shared_route_private.upload_batch_has_objects(uuid,uuid) TO ravdic_shared_writer;
CREATE FUNCTION public.ai_shared_upload_cancel_empty_v2(p_expected uuid,p_batch uuid,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;b ravdic_shared_route_private.upload_batches%ROWTYPE;h ravdic_shared_route_private.heads%ROWTYPE;nr bigint;
BEGIN u:=ravdic_shared_route_private.assert_upload_owner(p_expected);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,117));
 SELECT * INTO b FROM ravdic_shared_route_private.upload_batches WHERE user_id=u AND batch_id=p_batch FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 IF b.state='cancelled' THEN RETURN jsonb_build_object('state','cancelled','revision',b.revision);END IF;
 IF b.state<>'prepared' OR ravdic_shared_route_private.upload_batch_has_objects(u,p_batch) OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.upload_items WHERE user_id=u AND batch_id=p_batch AND state<>'pending') THEN RETURN jsonb_build_object('state','cleanup_required');END IF;
 SELECT * INTO h FROM ravdic_shared_route_private.heads WHERE user_id=u AND chat_id=b.chat_id FOR UPDATE;
 IF h.state IS DISTINCT FROM 'active' OR h.revision IS DISTINCT FROM b.revision THEN RETURN jsonb_build_object('state','conflict');END IF;
 nr:=h.revision+1;UPDATE ravdic_shared_route_private.heads SET revision=nr WHERE user_id=u AND chat_id=b.chat_id;
 UPDATE ravdic_shared_route_private.upload_batches SET state='cancelled',revision=nr WHERE user_id=u AND batch_id=p_batch;RETURN jsonb_build_object('state','cancelled','revision',nr);
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_upload_prepare_v2(uuid,uuid,uuid,bigint,jsonb),public.ai_shared_upload_status_v2(uuid,uuid),public.ai_shared_upload_inspect_v2(uuid,uuid,text,uuid,uuid),public.ai_shared_upload_claim_v2(uuid,uuid,text,uuid,uuid),public.ai_shared_upload_ack_v2(uuid,uuid,uuid,uuid,text,text),public.ai_shared_turn_prepare_files_v2(uuid,uuid,uuid,uuid,bigint,text,text,uuid),public.ai_shared_upload_cancel_empty_v2(uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT CREATE ON SCHEMA public TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_upload_prepare_v2(uuid,uuid,uuid,bigint,jsonb) OWNER TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_upload_status_v2(uuid,uuid) OWNER TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_turn_prepare_files_v2(uuid,uuid,uuid,uuid,bigint,text,text,uuid) OWNER TO ravdic_shared_writer;
ALTER FUNCTION public.ai_shared_upload_cancel_empty_v2(uuid,uuid,boolean) OWNER TO ravdic_shared_writer;
REVOKE CREATE ON SCHEMA public FROM ravdic_shared_writer;
GRANT EXECUTE ON FUNCTION public.ai_shared_upload_prepare_v2(uuid,uuid,uuid,bigint,jsonb),public.ai_shared_upload_status_v2(uuid,uuid),public.ai_shared_turn_prepare_files_v2(uuid,uuid,uuid,uuid,bigint,text,text,uuid),public.ai_shared_upload_cancel_empty_v2(uuid,uuid,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ai_shared_upload_inspect_v2(uuid,uuid,text,uuid,uuid),public.ai_shared_upload_claim_v2(uuid,uuid,text,uuid,uuid),public.ai_shared_upload_ack_v2(uuid,uuid,uuid,uuid,text,text) TO service_role;
COMMIT;
