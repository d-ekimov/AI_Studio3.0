\set ON_ERROR_STOP on
\ir shared-native-multi-attachment-bind-test.sql
\i /tmp/ravdic-native-delete-fixture.sql
CREATE FUNCTION ravdic_shared_route_private.is_sealed(p_owner uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$ SELECT EXISTS(SELECT 1 FROM ravdic_shared_route_private.pilot_accounts WHERE user_id=p_owner) $f$;
\ir shared-native-multi-attachment-cleanup-candidate.sql
\ir shared-native-multi-rich-history-candidate.sql
\i /tmp/ravdic-native-rich-create-fixture.sql
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab002';m uuid;BEGIN
 BEGIN PERFORM public.multi_041_restore(a,c,b,NULL,20);RAISE EXCEPTION 'legacy restore stripped rich history';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF NOT EXISTS(SELECT 1 FROM public.multi_041_restore_rich_v2(a,c,b,NULL,20) WHERE attachments->0->>'path'=current_setting('fixture.bind_path') AND content='file question') THEN RAISE EXCEPTION 'rich restore omitted file';END IF;
 IF EXISTS(SELECT 1 FROM public.multi_041_restore_rich_v2('22222222-2222-4222-8222-222222222222',c,b,NULL,20)) THEN RAISE EXCEPTION 'foreign rich restore exposed';END IF;
 SELECT id INTO STRICT m FROM public.multi_041_restore_rich_v2(a,c,b,NULL,20) WHERE role='user';
 PERFORM set_config('fixture.history_origin',m::text,false);
END $f$;
RESET ROLE;
UPDATE public.multi_rounds SET status='stopped',attempt_id=NULL,steps='[{"status":"stopped"}]' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab003';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab002';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab020';p jsonb:=current_setting('fixture.bind_plan')::jsonb||jsonb_build_object('prompt','next question');created uuid;BEGIN
 created:=public.multi_041_create(a,c,b,r,p);IF created<>r THEN RAISE EXCEPTION 'next round not created';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_rounds rr,jsonb_array_elements(rr.previous) v WHERE rr.id=r AND v->>'id'=current_setting('fixture.history_origin') AND v->'attachments'->0->>'path'=current_setting('fixture.bind_path')) THEN RAISE EXCEPTION 'actual previous snapshot lost attachments';END IF;
 BEGIN UPDATE public.multi_rounds SET previous='[]' WHERE id=r;RAISE EXCEPTION 'previous context changed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE public.multi_rounds SET status='claimed',attempt_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab021',step_cursor=0,steps='[{"status":"preparing"}]' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab020';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab002';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab020';at uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab021';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';origin uuid:=current_setting('fixture.history_origin')::uuid;p text:=current_setting('fixture.bind_path');x jsonb;BEGIN
 x:=public.multi_041_context_attachment_proof_v2(a,s,'aal2',c,b,r,at,origin,p,'fixture.txt','text/plain',12);IF x->>'state'<>'ready' OR x->>'sha256'<>repeat('a',64) THEN RAISE EXCEPTION 'historical proof failed %',x;END IF;
 x:=public.multi_041_context_attachment_proof_v2(a,s,'aal2',c,b,r,at,gen_random_uuid(),p,'fixture.txt','text/plain',12);IF x->>'state'<>'denied' THEN RAISE EXCEPTION 'foreign origin allowed';END IF;
 x:=public.multi_041_context_attachment_proof_v2(a,s,'aal2',c,b,r,gen_random_uuid(),origin,p,'fixture.txt','text/plain',12);IF x->>'state'<>'denied' THEN RAISE EXCEPTION 'wrong attempt allowed';END IF;
END $f$;
RESET ROLE;
UPDATE storage.objects SET version='after-snapshot-change' WHERE name=current_setting('fixture.bind_path');
SET ROLE service_role;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_context_attachment_proof_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab002','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab020','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab021',current_setting('fixture.history_origin')::uuid,current_setting('fixture.bind_path'),'fixture.txt','text/plain',12);IF x->>'state'<>'denied' THEN RAISE EXCEPTION 'historical replacement allowed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN RAISE NOTICE 'SHARED_NATIVE_MULTI_RICH_HISTORY_PASS exact rich restore, legacy refuses omission, real public next-round snapshot preserves file metadata, exact origin and preparing attempt proof, replacement denied';END $f$;
