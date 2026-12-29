\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
INSERT INTO auth.users VALUES('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $f$ SELECT nullif(current_setting('fixture.requester',true),'')::uuid $f$;
CREATE TABLE public.media_generation_tasks(user_id uuid NOT NULL REFERENCES auth.users(id),id text NOT NULL,kind text NOT NULL,model_id text NOT NULL,mode text NOT NULL,prompt text NOT NULL,status text NOT NULL,urls jsonb NOT NULL,reported_cost text,archived boolean NOT NULL DEFAULT false,created_at timestamptz NOT NULL,PRIMARY KEY(user_id,id));
CREATE SCHEMA ravdic_media_gallery_private;
CREATE TABLE ravdic_media_gallery_private.control(singleton boolean PRIMARY KEY,mode text NOT NULL,max_gallery_bytes bigint NOT NULL);
INSERT INTO ravdic_media_gallery_private.control VALUES(true,'pilot',800000000);
CREATE TABLE ravdic_media_gallery_private.pilot_accounts(user_id uuid PRIMARY KEY);
INSERT INTO ravdic_media_gallery_private.pilot_accounts VALUES('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
CREATE TABLE ravdic_media_gallery_private.assets(user_id uuid NOT NULL,task_id text NOT NULL,result_index integer NOT NULL,kind text NOT NULL,source_hash text NOT NULL,state text NOT NULL,claim_id uuid,import_inflight boolean NOT NULL DEFAULT false,object_key text,object_sha text,object_bytes bigint,object_mime text,created_at timestamptz DEFAULT now(),PRIMARY KEY(user_id,task_id,result_index),FOREIGN KEY(user_id,task_id) REFERENCES public.media_generation_tasks(user_id,id) ON DELETE RESTRICT);
-- Synthetic owner gate counterpart, not a copy of production function.
CREATE FUNCTION ravdic_media_gallery_private.authorize(p_expected uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT p_expected=auth.uid() AND current_setting('fixture.valid_session',true)='yes' AND EXISTS(SELECT 1 FROM ravdic_media_gallery_private.pilot_accounts WHERE user_id=p_expected)
$f$;
CREATE FUNCTION public.ai_gallery_list_v1(p_expected uuid,p_limit int,p_before_time timestamptz,p_before_task text,p_before_index int) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $f$
 SELECT jsonb_build_object('rows',coalesce(jsonb_agg(jsonb_build_object('taskId',task_id,'index',result_index,'kind',kind,'bytes',object_bytes,'mime',object_mime,'createdAt',created_at,'model','fixture','mode','synthetic','reportedProviderCost','123.45','userChargeMinor',null)),'[]'::jsonb),'next',null)
 FROM ravdic_media_gallery_private.assets WHERE user_id=p_expected AND state='ready'
$f$;
CREATE FUNCTION public.media_task_archive(p_user uuid,p_id text,p_reviewed boolean DEFAULT false) RETURNS boolean LANGUAGE plpgsql SET search_path='' AS $f$
DECLARE n int;BEGIN PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text,4783021));UPDATE public.media_generation_tasks SET archived=true,urls='[]' WHERE user_id=p_user AND id=p_id AND NOT archived;GET DIAGNOSTICS n=ROW_COUNT;RETURN n=1;END $f$;
GRANT SELECT,UPDATE ON public.media_generation_tasks TO service_role;
INSERT INTO public.media_generation_tasks VALUES
('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1','image','fixture','text','PRIVATE_PROMPT','success','["https://fixture.invalid/secret-1","https://fixture.invalid/secret-2"]','1.75',false,'2026-12-29T12:00:00Z'),
('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2','video','fixture','text','PRIVATE_PROMPT','success','["https://fixture.invalid/secret-3","https://fixture.invalid/secret-4"]','25.00',false,'2026-12-29T12:00:00Z'),
('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa3','audio','fixture','text','PRIVATE_PROMPT','success','["https://fixture.invalid/secret-5","https://fixture.invalid/secret-6"]','2.50',false,'2026-12-29T12:00:00Z'),
('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa4','image','fixture','text','PRIVATE_PROMPT','processing','["https://fixture.invalid/not-ready"]',null,false,'2026-12-29T12:00:00Z'),
('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa5','image','fixture','text','PRIVATE_PROMPT','success','["https://fixture.invalid/race"]','0.50',false,'2026-12-28T12:00:00Z'),
('22222222-2222-4222-8222-222222222222','bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb1','image','other','text','FOREIGN_PROMPT','success','["https://fixture.invalid/foreign"]','1.75',false,'2026-12-29T12:00:00Z');
INSERT INTO ravdic_media_gallery_private.assets(user_id,task_id,result_index,kind,source_hash,state,import_inflight,object_key,object_sha,object_bytes,object_mime)
 VALUES('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2',0,'video',repeat('a',64),'ready',false,'private-key',repeat('c',64),100,'video/mp4'),
 ('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2',1,'video',repeat('a',64),'fetching',true,null,null,null,null),
 ('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa3',1,'audio',repeat('a',64),'deleted',false,null,null,null,null);
\ir gallery-sync-v2-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_gallery_sync_capability_v2(uuid),public.ai_gallery_list_v2(uuid,integer,timestamptz,text,integer),public.ai_gallery_eligible_v2(uuid,integer,timestamptz,text,integer),public.ai_gallery_archive_status_v2(uuid,text) TO authenticated;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';r jsonb;BEGIN
 r:=public.ai_gallery_sync_capability_v2(a);IF r->>'enabled'<>'false' OR r->>'writeEnabled'<>'false' THEN RAISE EXCEPTION 'default enabled';END IF;
 BEGIN PERFORM public.ai_gallery_eligible_v2(a);RAISE EXCEPTION 'disabled route';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_media_gallery_private.control SET sync_read_ready=true,sync_write_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';r jsonb;BEGIN
 r:=public.ai_gallery_list_v2(a);IF r->>'state'<>'ok' OR r->'rows'->0->'reportedProviderCost' IS DISTINCT FROM 'null'::jsonb OR r->'rows'->0->'userChargeMinor' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'cost leak %',r;END IF;
 r:=public.ai_gallery_eligible_v2(a,2);IF r->'items'->0->>'taskId'<>'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa3' OR r->'items'->0->>'index'<>'0' OR r->'items'->1->>'taskId'<>'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2' OR r->'items'->1->>'index'<>'1' OR r->'items'->1->>'state'<>'pending_import' OR r::text LIKE '%https:%' OR r::text LIKE '%PRIVATE_PROMPT%' OR r::text LIKE '%FOREIGN%' OR r::text LIKE '%private-key%' THEN RAISE EXCEPTION 'eligible %',r;END IF;
 PERFORM set_config('fixture.next_gallery',(r->'next')::text,false);
 BEGIN PERFORM public.ai_gallery_eligible_v2(a,2,'2026-12-29T12:00:00Z','bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb1',0);RAISE EXCEPTION 'foreign cursor';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.ai_gallery_eligible_v2('22222222-2222-4222-8222-222222222222');RAISE EXCEPTION 'foreign owner';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.ai_gallery_archive_status_v2(a,'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2');IF r->>'state'<>'cleanup_required' OR jsonb_array_length(r->'items')<>2 THEN RAISE EXCEPTION 'archive status %',r;END IF;
END $f$;
RESET ROLE;
-- Cursor must remain valid while a different device materializes its last item.
UPDATE ravdic_media_gallery_private.assets SET state='ready',import_inflight=false,object_key='private-second-key',object_sha=repeat('d',64),object_bytes=100,object_mime='video/mp4' WHERE task_id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2' AND result_index=1;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c jsonb:=current_setting('fixture.next_gallery')::jsonb;r jsonb;BEGIN
 r:=public.ai_gallery_eligible_v2(a,2,(c->>'createdAt')::timestamptz,c->>'taskId',(c->>'index')::integer);
 IF r->'items'->0->>'taskId'<>'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1' OR r->'items'->0->>'index'<>'1' OR r->'items'->1->>'index'<>'0' THEN RAISE EXCEPTION 'cursor stability %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ BEGIN
 BEGIN PERFORM public.media_task_archive('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2');RAISE EXCEPTION 'archive bypass';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'gallery_cleanup_required' THEN RAISE;END IF;END;
END $f$;
RESET ROLE;
UPDATE ravdic_media_gallery_private.control SET sync_read_ready=false,sync_write_ready=false;
SET ROLE service_role;
DO $f$ BEGIN
 BEGIN PERFORM public.media_task_archive('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2');RAISE EXCEPTION 'disabled archive bypass';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'gallery_cleanup_required' THEN RAISE;END IF;END;
END $f$;
RESET ROLE;
UPDATE ravdic_media_gallery_private.assets SET state='deleted',import_inflight=false,object_key=null,object_sha=null,object_bytes=null,object_mime=null WHERE task_id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2';
SET ROLE service_role;
DO $f$ BEGIN
 IF NOT public.media_task_archive('11111111-1111-4111-8111-111111111111','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2') THEN RAISE EXCEPTION 'archive after cleanup failed';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.media_generation_tasks WHERE id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2' AND archived AND urls='[]' AND reported_cost='25.00') THEN RAISE EXCEPTION 'billing history lost';END IF;
 RAISE NOTICE 'GALLERY_SYNC_SQL_PASS private metadata, exact cursor, no source URL/cost leak, archive guard, tombstones and billing preserved';
END $f$;
