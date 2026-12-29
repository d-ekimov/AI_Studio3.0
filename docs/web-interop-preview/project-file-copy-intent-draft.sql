-- Isolated project-source copy intents. The destination remains an existing ordinary/native upload item.
-- No direct Storage ACL or provider change. Rollback and no GRANT until end-to-end approval.
BEGIN;
ALTER TABLE ravdic_shared_route_private.control ADD COLUMN project_file_copy_ready boolean NOT NULL DEFAULT false;
CREATE TABLE ravdic_shared_route_private.project_file_copy_intents(
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 kind text NOT NULL CHECK(kind IN('chat','multi')),
 batch_id uuid NOT NULL,item_id uuid NOT NULL,
 project_id uuid NOT NULL,source_id uuid NOT NULL,
 workspace_revision bigint NOT NULL CHECK(workspace_revision>=0),session_id uuid NOT NULL,
 descriptor_digest bytea NOT NULL CHECK(octet_length(descriptor_digest)=32),
 source_sha text NOT NULL CHECK(source_sha ~ '^[0-9a-f]{64}$'),
 cap uuid NOT NULL DEFAULT gen_random_uuid(),
 stage text NOT NULL DEFAULT 'reserved' CHECK(stage IN('reserved','admitted','received')),
 destination_claim uuid,
 PRIMARY KEY(kind,batch_id,item_id),
 CHECK(stage='reserved' OR destination_claim IS NOT NULL)
);
ALTER TABLE ravdic_shared_route_private.project_file_copy_intents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_shared_route_private.project_file_copy_intents FROM PUBLIC,anon,authenticated,service_role;

-- Enforce copy-only state changes on a bound destination. Generic raw upload service cannot claim or
-- acknowledge this item, and cannot alter identity/descriptor. On ordinary/native batch deletion remove
-- only the opaque receipt, never the source file. No direct Storage delete.
CREATE FUNCTION ravdic_shared_route_private.project_file_copy_item_fence() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE k text;i ravdic_shared_route_private.project_file_copy_intents%ROWTYPE;BEGIN
 k:=CASE TG_TABLE_NAME WHEN 'upload_items' THEN 'chat' WHEN 'native_multi_items' THEN 'multi' ELSE NULL END;
 IF k IS NULL THEN RAISE EXCEPTION 'copy table scope';END IF;
 IF TG_OP='DELETE' THEN
  DELETE FROM ravdic_shared_route_private.project_file_copy_intents WHERE kind=k AND batch_id=OLD.batch_id AND item_id=OLD.item_id AND user_id=OLD.user_id;
  RETURN OLD;
 END IF;
 SELECT * INTO i FROM ravdic_shared_route_private.project_file_copy_intents WHERE kind=k AND batch_id=OLD.batch_id AND item_id=OLD.item_id;
 IF NOT FOUND THEN RETURN NEW;END IF;
 IF NEW.user_id IS DISTINCT FROM OLD.user_id OR NEW.batch_id IS DISTINCT FROM OLD.batch_id OR NEW.item_id IS DISTINCT FROM OLD.item_id OR NEW.path IS DISTINCT FROM OLD.path OR NEW.name IS DISTINCT FROM OLD.name OR NEW.mime IS DISTINCT FROM OLD.mime OR NEW.size IS DISTINCT FROM OLD.size OR NEW.sha IS DISTINCT FROM OLD.sha THEN RAISE EXCEPTION 'project copy identity immutable' USING ERRCODE='42501';END IF;
 IF current_setting('ravdic.project_file_copy_cap',true) IS DISTINCT FROM i.cap::text THEN RAISE EXCEPTION 'project copy worker required' USING ERRCODE='42501';END IF;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.project_file_copy_item_fence() FROM PUBLIC,anon,authenticated,service_role;
DO $f$ BEGIN
 IF to_regclass('ravdic_shared_route_private.upload_items') IS NOT NULL THEN
  EXECUTE 'CREATE TRIGGER project_copy_item_fence BEFORE UPDATE OR DELETE ON ravdic_shared_route_private.upload_items FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.project_file_copy_item_fence()';
 END IF;
 IF to_regclass('ravdic_shared_route_private.native_multi_items') IS NOT NULL THEN
  EXECUTE 'CREATE TRIGGER project_copy_item_fence BEFORE UPDATE OR DELETE ON ravdic_shared_route_private.native_multi_items FOR EACH ROW EXECUTE FUNCTION ravdic_shared_route_private.project_file_copy_item_fence()';
 END IF;
END $f$;
CREATE FUNCTION ravdic_shared_route_private.project_file_copy_kind_ready(p_kind text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce((SELECT project_file_copy_ready AND project_files_ready AND workspace_ready FROM ravdic_shared_route_private.control WHERE singleton),false)
 AND ravdic_shared_route_private.project_file_bucket_ready()
 AND EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid=to_regclass(CASE p_kind WHEN 'chat' THEN 'ravdic_shared_route_private.upload_items' WHEN 'multi' THEN 'ravdic_shared_route_private.native_multi_items' ELSE NULL END) AND tgname='project_copy_item_fence' AND tgfoid='ravdic_shared_route_private.project_file_copy_item_fence()'::regprocedure AND tgenabled IN('O','A'))
$f$;
CREATE FUNCTION ravdic_shared_route_private.project_file_copy_descriptor(p_owner uuid,p_kind text,p_item uuid,d jsonb) RETURNS bytea
LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $f$
DECLARE ext text;BEGIN
 IF p_kind NOT IN('chat','multi') OR d IS NULL OR d->>'chat' IS NULL OR d->>'path' IS NULL OR d->>'sha256' IS NULL THEN RETURN NULL;END IF;
 ext:=split_part(d->>'path','.',2);
 IF d->>'path' IS DISTINCT FROM (p_owner::text||'/'||p_kind||'/'||(d->>'chat')||'/'||p_item::text||'.'||ext) THEN RETURN NULL;END IF;
 IF NOT ravdic_shared_route_private.upload_descriptor_valid(jsonb_build_object('name',d->>'name','mime',d->>'mime','size',d->'size','ext',ext,'sha256',d->>'sha256')) THEN RETURN NULL;END IF;
 RETURN sha256(convert_to(jsonb_build_object('chat',d->>'chat','path',d->>'path','name',d->>'name','mime',d->>'mime','size',d->'size','sha256',d->>'sha256')::text,'UTF8'));
END $f$;
CREATE FUNCTION ravdic_shared_route_private.project_file_copy_destination(p_owner uuid,p_session uuid,p_aal text,p_kind text,p_batch uuid,p_item uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF p_kind='chat' THEN RETURN public.ai_shared_upload_inspect_v2(p_owner,p_session,p_aal,p_batch,p_item);
 ELSIF p_kind='multi' THEN RETURN public.multi_041_upload_inspect_v2(p_owner,p_session,p_aal,p_batch,p_item);END IF;
 RETURN jsonb_build_object('state','invalid');
END $f$;
REVOKE ALL ON FUNCTION ravdic_shared_route_private.project_file_copy_kind_ready(text),ravdic_shared_route_private.project_file_copy_descriptor(uuid,text,uuid,jsonb),ravdic_shared_route_private.project_file_copy_destination(uuid,uuid,text,text,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.ai_shared_project_file_copy_capability_v1(p_expected uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u uuid;BEGIN
 u:=ravdic_shared_route_private.workspace_owner(p_expected);
 RETURN jsonb_build_object('version',1,'ordinary',ravdic_shared_route_private.project_file_copy_kind_ready('chat'),'multi',ravdic_shared_route_private.project_file_copy_kind_ready('multi'));
END $f$;
CREATE FUNCTION public.ai_shared_project_file_copy_reserve_v1(p_owner uuid,p_session uuid,p_aal text,p_kind text,p_batch uuid,p_item uuid,p_project uuid,p_file uuid,p_revision bigint,p_confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE i ravdic_shared_route_private.project_file_copy_intents%ROWTYPE;d jsonb;s jsonb;dig bytea;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF p_confirmed IS DISTINCT FROM true THEN RETURN jsonb_build_object('state','consent_required');END IF;
 IF p_kind NOT IN('chat','multi') OR p_batch IS NULL OR p_item IS NULL OR p_project IS NULL OR p_file IS NULL OR p_revision IS NULL OR p_revision<0 THEN RETURN jsonb_build_object('state','invalid');END IF;
 IF NOT ravdic_shared_route_private.project_file_copy_kind_ready(p_kind) THEN RETURN jsonb_build_object('state','denied');END IF;
 -- Lock workspace before ordinary/native owner lock, same order as project turn prepare.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,CASE p_kind WHEN 'chat' THEN 117 ELSE 42 END));
 SELECT * INTO i FROM ravdic_shared_route_private.project_file_copy_intents WHERE kind=p_kind AND batch_id=p_batch AND item_id=p_item FOR UPDATE;
 IF FOUND THEN
  IF i.user_id IS DISTINCT FROM p_owner OR i.session_id IS DISTINCT FROM p_session OR i.project_id IS DISTINCT FROM p_project OR i.source_id IS DISTINCT FROM p_file OR i.workspace_revision IS DISTINCT FROM p_revision THEN RETURN jsonb_build_object('state','request_conflict');END IF;
  d:=ravdic_shared_route_private.project_file_copy_destination(p_owner,p_session,p_aal,p_kind,p_batch,p_item);
  IF ravdic_shared_route_private.project_file_copy_descriptor(p_owner,p_kind,p_item,d) IS DISTINCT FROM i.descriptor_digest THEN RETURN jsonb_build_object('state','request_conflict');END IF;
  RETURN jsonb_build_object('state',i.stage);
 END IF;
 -- Lock exact destination row against independent batched cleanup and generic claim.
 IF p_kind='chat' THEN PERFORM 1 FROM ravdic_shared_route_private.upload_items WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item FOR UPDATE;
 ELSE PERFORM 1 FROM ravdic_shared_route_private.native_multi_items WHERE user_id=p_owner AND batch_id=p_batch AND item_id=p_item FOR UPDATE;END IF;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 d:=ravdic_shared_route_private.project_file_copy_destination(p_owner,p_session,p_aal,p_kind,p_batch,p_item);
 IF d->>'state'<>'pending' THEN RETURN jsonb_build_object('state','conflict');END IF;
 s:=public.ai_shared_project_file_copy_binding_v1(p_owner,p_session,p_aal,p_project,p_file,p_revision);
 IF s->>'state'<>'active' THEN RETURN jsonb_build_object('state',s->>'state');END IF;
 dig:=ravdic_shared_route_private.project_file_copy_descriptor(p_owner,p_kind,p_item,d);
 IF dig IS NULL OR d->>'name' IS DISTINCT FROM s->>'name' OR d->>'mime' IS DISTINCT FROM s->>'mime' OR d->'size' IS DISTINCT FROM s->'bytes' OR d->>'sha256' IS DISTINCT FROM s->>'sha256' THEN RETURN jsonb_build_object('state','reference_conflict');END IF;
 INSERT INTO ravdic_shared_route_private.project_file_copy_intents(user_id,kind,batch_id,item_id,project_id,source_id,workspace_revision,session_id,descriptor_digest,source_sha)
 VALUES(p_owner,p_kind,p_batch,p_item,p_project,p_file,p_revision,p_session,dig,s->>'sha256');
 RETURN jsonb_build_object('state','reserved');
END $f$;
CREATE FUNCTION public.ai_shared_project_file_copy_inspect_v1(p_owner uuid,p_session uuid,p_aal text,p_kind text,p_batch uuid,p_item uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE i ravdic_shared_route_private.project_file_copy_intents%ROWTYPE;d jsonb;s jsonb;BEGIN
 PERFORM ravdic_shared_route_private.assert_service_claim_owner(p_owner,p_session,p_aal);
 IF NOT ravdic_shared_route_private.project_file_copy_kind_ready(p_kind) THEN RETURN jsonb_build_object('state','denied');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,318));
 PERFORM pg_advisory_xact_lock(hashtextextended(p_owner::text,CASE p_kind WHEN 'chat' THEN 117 ELSE 42 END));
 SELECT * INTO i FROM ravdic_shared_route_private.project_file_copy_intents WHERE user_id=p_owner AND session_id=p_session AND kind=p_kind AND batch_id=p_batch AND item_id=p_item;
 IF NOT FOUND THEN RETURN jsonb_build_object('state','not_found');END IF;
 d:=ravdic_shared_route_private.project_file_copy_destination(p_owner,p_session,p_aal,p_kind,p_batch,p_item);
 IF ravdic_shared_route_private.project_file_copy_descriptor(p_owner,p_kind,p_item,d) IS DISTINCT FROM i.descriptor_digest THEN RETURN jsonb_build_object('state','conflict');END IF;
 IF i.stage='reserved' THEN
  IF d->>'state'<>'pending' THEN RETURN jsonb_build_object('state','conflict');END IF;
  s:=public.ai_shared_project_file_copy_binding_v1(p_owner,p_session,p_aal,i.project_id,i.source_id,i.workspace_revision);
  IF s->>'state'<>'active' OR s->>'sha256' IS DISTINCT FROM i.source_sha THEN RETURN jsonb_build_object('state','conflict');END IF;
  RETURN jsonb_build_object('state','reserved','source',s,'destination',d);
 ELSIF i.stage='admitted' AND d->>'state' IN('claimed','unknown') AND d->>'claim'=i.destination_claim::text THEN RETURN jsonb_build_object('state','admitted','destination',d);
 ELSIF i.stage='received' AND d->>'state'='received' THEN RETURN jsonb_build_object('state','received','destination',d);
 END IF;
 RETURN jsonb_build_object('state','conflict');
END $f$;
CREATE FUNCTION public.ai_shared_project_file_copy_claim_v1(p_owner uuid,p_session uuid,p_aal text,p_kind text,p_batch uuid,p_item uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE i ravdic_shared_route_private.project_file_copy_intents%ROWTYPE;r jsonb;ins jsonb;BEGIN
 ins:=public.ai_shared_project_file_copy_inspect_v1(p_owner,p_session,p_aal,p_kind,p_batch,p_item);
 IF ins->>'state'<>'reserved' THEN RETURN jsonb_build_object('state',ins->>'state');END IF;
 SELECT * INTO STRICT i FROM ravdic_shared_route_private.project_file_copy_intents WHERE user_id=p_owner AND session_id=p_session AND kind=p_kind AND batch_id=p_batch AND item_id=p_item FOR UPDATE;
 PERFORM set_config('ravdic.project_file_copy_cap',i.cap::text,true);
 IF p_kind='chat' THEN r:=public.ai_shared_upload_claim_v2(p_owner,p_session,p_aal,p_batch,p_item);ELSE r:=public.multi_041_upload_claim_v2(p_owner,p_session,p_aal,p_batch,p_item);END IF;
 PERFORM set_config('ravdic.project_file_copy_cap','',true);
 IF r->>'state'<>'admitted' THEN RETURN r;END IF;
 IF r->>'path' IS DISTINCT FROM ins->'destination'->>'path' OR r->>'sha256' IS DISTINCT FROM i.source_sha OR r->>'claim' IS NULL THEN RAISE EXCEPTION 'copy destination proof mismatch';END IF;
 UPDATE ravdic_shared_route_private.project_file_copy_intents SET stage='admitted',destination_claim=(r->>'claim')::uuid WHERE kind=p_kind AND batch_id=p_batch AND item_id=p_item;
 RETURN r;
END $f$;
CREATE FUNCTION public.ai_shared_project_file_copy_ack_v1(p_owner uuid,p_session uuid,p_aal text,p_kind text,p_batch uuid,p_item uuid,p_claim uuid,p_outcome text,p_sha text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE i ravdic_shared_route_private.project_file_copy_intents%ROWTYPE;r jsonb;ins jsonb;BEGIN
 IF p_outcome NOT IN('received','unknown','not_sent') OR p_outcome IS NULL THEN RETURN jsonb_build_object('state','invalid');END IF;
 ins:=public.ai_shared_project_file_copy_inspect_v1(p_owner,p_session,p_aal,p_kind,p_batch,p_item);
 IF ins->>'state' NOT IN('admitted','received') THEN RETURN jsonb_build_object('state','conflict');END IF;
 SELECT * INTO STRICT i FROM ravdic_shared_route_private.project_file_copy_intents WHERE user_id=p_owner AND session_id=p_session AND kind=p_kind AND batch_id=p_batch AND item_id=p_item FOR UPDATE;
 IF i.destination_claim IS DISTINCT FROM p_claim THEN RETURN jsonb_build_object('state','claim_conflict');END IF;
 IF p_outcome='received' AND p_sha IS DISTINCT FROM i.source_sha THEN RETURN jsonb_build_object('state','not_verified');END IF;
 IF i.stage='received' THEN RETURN jsonb_build_object('state','received');END IF;
 -- Once admitted, never reset pending; ambiguous copy is reconciled or explicitly cleaned.
 PERFORM set_config('ravdic.project_file_copy_cap',i.cap::text,true);
 IF p_kind='chat' THEN r:=public.ai_shared_upload_ack_v2(p_owner,p_batch,p_item,p_claim,CASE WHEN p_outcome='received' THEN 'received' ELSE 'unknown' END,p_sha);
 ELSE r:=public.multi_041_upload_ack_v2(p_owner,p_batch,p_item,p_claim,CASE WHEN p_outcome='received' THEN 'received' ELSE 'unknown' END,p_sha);END IF;
 PERFORM set_config('ravdic.project_file_copy_cap','',true);
 IF r->>'state'='received' THEN UPDATE ravdic_shared_route_private.project_file_copy_intents SET stage='received' WHERE kind=p_kind AND batch_id=p_batch AND item_id=p_item;END IF;
 RETURN r;
END $f$;
REVOKE ALL ON FUNCTION public.ai_shared_project_file_copy_capability_v1(uuid),public.ai_shared_project_file_copy_reserve_v1(uuid,uuid,text,text,uuid,uuid,uuid,uuid,bigint,boolean),public.ai_shared_project_file_copy_inspect_v1(uuid,uuid,text,text,uuid,uuid),public.ai_shared_project_file_copy_claim_v1(uuid,uuid,text,text,uuid,uuid),public.ai_shared_project_file_copy_ack_v1(uuid,uuid,text,text,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
ROLLBACK;
