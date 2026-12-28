\set ON_ERROR_STOP on
DO $g$ BEGIN IF current_database()<>'ravdic_gallery_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'fixture-only database required';END IF;END $g$;
CREATE FUNCTION pg_temp.check_true(ok boolean,label text) RETURNS void LANGUAGE plpgsql AS $f$ BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAILED: %',label;END IF;RAISE NOTICE 'PASS: %',label;END $f$;
INSERT INTO public.media_generation_tasks(user_id,id,kind,model_id,mode,status,urls,reported_cost) VALUES
 ('10000000-0000-4000-8000-000000000001',repeat('1',32),'image','recraft-v4-1','flash','success','["https://api.gen-api.ru/fixture-a.png","https://api.gen-api.ru/fixture-late.png","https://api.gen-api.ru/fixture-changed.png","https://api.gen-api.ru/fixture-unknown.png","https://api.gen-api.ru/fixture-before.png"]','1.75'),
 ('10000000-0000-4000-8000-000000000002',repeat('1',32),'image','recraft-v4-1','flash','success','["https://api.gen-api.ru/fixture-b.png"]','1.75'),
 ('10000000-0000-4000-8000-000000000001',repeat('2',32),'video','gemini-omni-flash-1-2','text','processing','[]',NULL);
DO $f$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';b uuid:='10000000-0000-4000-8000-000000000002';task text:=repeat('1',32);cl uuid:='20000000-0000-4000-8000-000000000001';res jsonb;h text;key text;sha text:=repeat('a',64);list jsonb;BEGIN
 res:=gallery_private.begin_import(a,task,0,cl);h:=res->>'sourceHash';
 PERFORM pg_temp.check_true(res->>'claimed'='true' AND res->>'sourceUrl'='https://api.gen-api.ru/fixture-a.png','one import claimed from trusted stored successful task');
 PERFORM pg_temp.check_true(gallery_private.begin_import(a,task,0,gen_random_uuid())->>'claimed'='false','duplicate worker cannot claim source again');
 PERFORM pg_temp.check_true(gallery_private.private_read_key(b,task,0) IS NULL,'same task ID for other user does not inherit asset');
 BEGIN PERFORM gallery_private.begin_import(a,repeat('2',32),0,gen_random_uuid());RAISE EXCEPTION 'processing source accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;RAISE NOTICE 'PASS: pending generation not imported';
 key:=gallery_private.expected_key(a,task,0,'image',sha,100,'image/png');
 BEGIN PERFORM gallery_private.complete_import(a,task,0,cl,h,b::text||'/wrong.png',sha,100,'image/png');RAISE EXCEPTION 'foreign path accepted';EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM<>'Gallery object path mismatch' THEN RAISE;END IF;END;RAISE NOTICE 'PASS: cross-owner and wrong object paths rejected';
 PERFORM pg_temp.check_true(gallery_private.complete_import(a,task,0,cl,h,key,sha,100,'image/png')='ready','verified trusted storage attestation marks ready in metadata');
 PERFORM pg_temp.check_true(gallery_private.complete_import(a,task,0,cl,h,key,sha,100,'image/png')='identical_ready','same completion is idempotent');
 list:=gallery_private.list_ready(a);
 PERFORM pg_temp.check_true(jsonb_array_length(list)=1 AND list->0->>'reportedProviderCost'='1.75' AND list->0->'userChargeMinor'='null'::jsonb AND list::text NOT LIKE '%https://%' AND list::text NOT LIKE '%objectKey%' AND list::text NOT LIKE '%10000000-0000-4000-8000-%','own gallery metadata contains no provider URLs, private object paths or invented user charge');
 PERFORM pg_temp.check_true(gallery_private.private_read_key(a,task,0)->>'objectKey'=key AND gallery_private.private_read_key(b,task,0) IS NULL,'trusted private read key scoped to owner');
 BEGIN PERFORM gallery_private.begin_delete(a,task,0,false);RAISE EXCEPTION 'unconfirmed deletion accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;RAISE NOTICE 'PASS: deletion requires explicit confirmation';
 res:=gallery_private.begin_delete(a,task,0,true);
 PERFORM pg_temp.check_true(res->>'objectKey'=key AND gallery_private.private_read_key(a,task,0) IS NULL AND jsonb_array_length(gallery_private.list_ready(a))=0,'delete starts by hiding file, returns only exact private key');
 BEGIN PERFORM gallery_private.complete_delete(a,task,0,key,false);RAISE EXCEPTION 'unverified storage deletion accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM gallery_private.complete_delete(a,task,0,b::text||'/wrong',true);RAISE EXCEPTION 'foreign deletion accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 RAISE NOTICE 'PASS: delete completion requires matching object and confirmed absence';
 PERFORM pg_temp.check_true(gallery_private.complete_delete(a,task,0,key,true),'delete transport confirmation accepted');
 PERFORM pg_temp.check_true((SELECT object_key IS NULL AND object_sha IS NULL AND state='deleted' FROM gallery_private.assets WHERE user_id=a AND task_id=task AND result_index=0),'confirmed absent object clears metadata, retains tombstone');
 PERFORM pg_temp.check_true(gallery_private.begin_import(a,task,0,gen_random_uuid())->>'state'='deleted','deleted output never reimported');
END $f$;
DO $f$ DECLARE a uuid:='10000000-0000-4000-8000-000000000001';task text:=repeat('1',32);claim uuid:=gen_random_uuid();res jsonb;h text;sha text:=repeat('b',64);key text;BEGIN
 res:=gallery_private.begin_import(a,task,1,claim);h:=res->>'sourceHash';key:=gallery_private.expected_key(a,task,1,'image',sha,123,'image/png');
 PERFORM pg_temp.check_true(gallery_private.begin_delete(a,task,1,true)->>'pendingImport'='true','deletion races in-flight import');
 BEGIN PERFORM gallery_private.complete_delete(a,task,1,NULL,true);RAISE EXCEPTION 'in-flight import deleted prematurely';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;RAISE NOTICE 'PASS: cannot tombstone while upload outcome pending';
 PERFORM pg_temp.check_true(gallery_private.complete_import(a,task,1,claim,h,key,sha,123,'image/png')='cleanup_required','late import marked cleanup');
 PERFORM pg_temp.check_true(gallery_private.private_read_key(a,task,1) IS NULL,'late upload remains private and moves directly to cleanup');
 res:=gallery_private.begin_delete(a,task,1,true);
 PERFORM pg_temp.check_true(res->>'objectKey'=key AND gallery_private.complete_delete(a,task,1,key,true),'exact late private object removed, no resurrection');
 claim:=gen_random_uuid();res:=gallery_private.begin_import(a,task,2,claim);h:=res->>'sourceHash';sha:=repeat('c',64);key:=gallery_private.expected_key(a,task,2,'image',sha,123,'image/png');
 UPDATE public.media_generation_tasks SET urls=jsonb_set(urls,'{2}','"https://api.gen-api.ru/fixture-other.png"') WHERE user_id=a AND id=task;
 PERFORM pg_temp.check_true(gallery_private.complete_import(a,task,2,claim,h,key,sha,123,'image/png')='review_required','source change quarantined');
 PERFORM pg_temp.check_true(gallery_private.private_read_key(a,task,2) IS NULL,'changed provider result never published under old claim');
 claim:=gen_random_uuid();res:=gallery_private.begin_import(a,task,3,claim);
 PERFORM pg_temp.check_true(gallery_private.fail_import(a,task,3,claim,false)='review_required','unknown import marked review');
 PERFORM pg_temp.check_true(gallery_private.begin_import(a,task,3,gen_random_uuid())->>'claimed'='false','uncertain upload outcome not retried automatically');
 PERFORM pg_temp.check_true(gallery_private.begin_delete(a,task,3,true)->>'pendingImport'='true','uncertain upload retained for reconciliation before deletion');
 PERFORM pg_temp.check_true(gallery_private.fail_import(a,task,3,claim,true)='no_object_verified','later storage absence verified');
 PERFORM pg_temp.check_true(gallery_private.complete_delete(a,task,3,NULL,true),'confirmed no object permits tombstone');
 res:=gallery_private.begin_delete(a,task,4,true);
 PERFORM pg_temp.check_true(res->>'state'='deleted' AND gallery_private.begin_import(a,task,4,gen_random_uuid())->>'claimed'='false','deletion before import creates tombstone and prevents background import');
END $f$;
SELECT pg_temp.check_true(NOT has_schema_privilege('authenticated','gallery_private','USAGE') AND NOT has_function_privilege('service_role','gallery_private.begin_import(uuid,text,integer,uuid)','EXECUTE'),'no browser or service role private import grant');
