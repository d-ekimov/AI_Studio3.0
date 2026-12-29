\set ON_ERROR_STOP on
\ir native-canonical-project-v4-test.sql
\ir project-file-copy-intent-setup.sql
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed01';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed04';f uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed02';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed05';round uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaed06';r jsonb;BEGIN
 r:=public.ai_shared_project_file_copy_capability_v1(a);IF r->>'ordinary'<>'false' OR r->>'multi'<>'true' THEN RAISE EXCEPTION 'copy route scope %',r;END IF;
 r:=public.ai_shared_project_file_manifest_v1(a,p,3,ARRAY[f],true);IF r->>'state'<>'ready' THEN RAISE EXCEPTION 'manifest %',r;END IF;
 r:=public.multi_041_upload_prepare_v3(a,c,b,round,gen_random_uuid(),'[{"name":"source.txt","ext":"txt","mime":"text/plain","size":12,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]',ARRAY['gpt-6-sol','gemini-3-7-flash']);IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'destination native %',r;END IF;
 PERFORM set_config('fixture.copy_kind','multi',false);PERFORM set_config('fixture.copy_batch',r->>'batch',false);PERFORM set_config('fixture.copy_item',r->'items'->0->>'item',false);
END $f$;
RESET ROLE;
\ir project-file-copy-intent-common-test.sql
