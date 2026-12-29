\set ON_ERROR_STOP on
\ir shared-native-multi-attachment-proof-test.sql
ALTER TABLE storage.objects ADD COLUMN archived_at timestamptz,ADD COLUMN is_delete_marker boolean DEFAULT false;
CREATE FUNCTION ravdic_shared_route_private.assert_prepare_owner(p_expected uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN IF p_expected IS DISTINCT FROM auth.uid() OR current_setting('fixture.valid_session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'fixture owner denied' USING ERRCODE='42501';END IF;RETURN p_expected;END $f$;
CREATE FUNCTION ravdic_shared_route_private.upload_descriptor_valid(f jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $f$
DECLARE n numeric;ext text;mime text;
BEGIN
 IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (SELECT count(*) FROM jsonb_object_keys(f))<>5 OR jsonb_typeof(f->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(f->'ext') IS DISTINCT FROM 'string' OR jsonb_typeof(f->'mime') IS DISTINCT FROM 'string' OR jsonb_typeof(f->'size') IS DISTINCT FROM 'number' OR jsonb_typeof(f->'sha256') IS DISTINCT FROM 'string' THEN RETURN false;END IF;
 ext:=f->>'ext';mime:=f->>'mime';n:=(f->>'size')::numeric;
 RETURN length(btrim(f->>'name')) BETWEEN 1 AND 255 AND length(f->>'name')<=255 AND n=trunc(n) AND n BETWEEN 1 AND 10485760 AND (f->>'sha256')~'^[0-9a-f]{64}$' AND mime IS NOT DISTINCT FROM (CASE ext WHEN 'png' THEN 'image/png' WHEN 'jpg' THEN 'image/jpeg' WHEN 'jpeg' THEN 'image/jpeg' WHEN 'webp' THEN 'image/webp' WHEN 'pdf' THEN 'application/pdf' WHEN 'txt' THEN 'text/plain' WHEN 'csv' THEN 'text/csv' WHEN 'docx' THEN 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' WHEN 'xlsx' THEN 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' WHEN 'pptx' THEN 'application/vnd.openxmlformats-officedocument.presentationml.presentation' END);
END $f$;
\ir shared-native-multi-upload-ticket-candidate.sql
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN PERFORM public.multi_041_upload_prepare_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa92','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa93','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa94','[]');RAISE EXCEPTION 'default enabled';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET native_multi_upload_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa92';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa93';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa94';f jsonb:='[{"name":"fixture.txt","ext":"txt","mime":"text/plain","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]';x jsonb;BEGIN
 x:=public.multi_041_upload_prepare_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa11',gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),f);IF x->>'state'<>'conflict' THEN RAISE EXCEPTION 'unbound rich legacy chat duplicated';END IF;
 x:=public.multi_041_upload_prepare_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),f);IF x->>'state'<>'conflict' THEN RAISE EXCEPTION 'deleted bridge resurrected';END IF;
 x:=public.multi_041_upload_prepare_v2(a,c,b,r,rq,f);IF x->>'state'<>'prepared' THEN RAISE EXCEPTION 'prepare failed %',x;END IF;
 PERFORM set_config('fixture.native_upload_batch',x->>'batch',false);PERFORM set_config('fixture.native_upload_item',x->'items'->0->>'item',false);
 x:=public.multi_041_upload_prepare_v2(a,c,b,r,rq,f);IF x->>'batch'<>current_setting('fixture.native_upload_batch') THEN RAISE EXCEPTION 'lost prepare duplicated';END IF;
 x:=public.multi_041_upload_prepare_v2(a,c,b,gen_random_uuid(),rq,f);IF x->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed round replay';END IF;
 x:=public.multi_041_upload_prepare_v2(a,c,b,gen_random_uuid(),gen_random_uuid(),f);IF x->>'state'<>'upload_pending' THEN RAISE EXCEPTION 'second active upload';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';b uuid:=current_setting('fixture.native_upload_batch')::uuid;i uuid:=current_setting('fixture.native_upload_item')::uuid;x jsonb;BEGIN
 x:=public.multi_041_upload_claim_v2(a,s,'aal2',b,i);IF x->>'state'<>'admitted' OR x->>'path'<>a::text||'/multi/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa91/'||i::text||'.txt' THEN RAISE EXCEPTION 'claim mismatch %',x;END IF;
 PERFORM set_config('fixture.native_upload_path',x->>'path',false);PERFORM set_config('fixture.native_upload_claim',x->>'claim',false);
 x:=public.multi_041_upload_claim_v2(a,s,'aal2',b,i);IF x->>'state'<>'claimed' THEN RAISE EXCEPTION 'duplicate write claim';END IF;
 x:=public.multi_041_upload_ack_v2(a,b,i,current_setting('fixture.native_upload_claim')::uuid,'received',repeat('a',64));IF x->>'state'<>'not_verified' THEN RAISE EXCEPTION 'metadata missing acknowledged';END IF;
END $f$;
RESET ROLE;
-- Synthetic Storage metadata only; worker and real Storage tests cover actual byte transport.
INSERT INTO storage.objects(id,bucket_id,name,version,metadata) VALUES(gen_random_uuid(),'chat-attachments',current_setting('fixture.native_upload_path'),'verified-local-version','{"size":12,"mimetype":"text/plain"}');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:=current_setting('fixture.native_upload_batch')::uuid;i uuid:=current_setting('fixture.native_upload_item')::uuid;c uuid:=current_setting('fixture.native_upload_claim')::uuid;x jsonb;BEGIN
 x:=public.multi_041_upload_ack_v2(a,b,i,c,'received',repeat('b',64));IF x->>'state'<>'not_verified' THEN RAISE EXCEPTION 'wrong bytes hash accepted';END IF;
 x:=public.multi_041_upload_ack_v2(a,b,i,c,'received',repeat('a',64));IF x->>'state'<>'received' THEN RAISE EXCEPTION 'verified upload not accepted';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE x jsonb;BEGIN x:=public.multi_041_upload_status_v2('11111111-1111-4111-8111-111111111111',current_setting('fixture.native_upload_batch')::uuid);IF x->>'state'<>'ready' OR x->'items'->0->>'state'<>'received' THEN RAISE EXCEPTION 'batch not ready %',x;END IF;END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM public.multi_rounds WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa93') THEN RAISE EXCEPTION 'upload created provider round';END IF;
 RAISE NOTICE 'SHARED_NATIVE_MULTI_UPLOAD_TICKET_PASS exact owner and prospective round, one write claim, hash/version receipt, no round or provider dispatch';
END $f$;
