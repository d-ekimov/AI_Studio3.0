\set ON_ERROR_STOP on
\ir shared-project-research-test.sql
-- Compose the real workspace migration with the existing ordinary-chat/research chain.
CREATE TABLE public.ai_projects(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,name text NOT NULL,description text NOT NULL DEFAULT '',state text NOT NULL DEFAULT 'В работе',icon text NOT NULL DEFAULT '✧',color text NOT NULL DEFAULT 'purple-bg',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.ai_tasks(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,project_id uuid REFERENCES public.ai_projects(id) ON DELETE SET NULL,title text NOT NULL,description text NOT NULL DEFAULT '',done boolean NOT NULL DEFAULT false,tag text NOT NULL DEFAULT 'Новая',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.ai_projects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_tasks ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ai_projects,public.ai_tasks TO authenticated,service_role;
CREATE POLICY fixture_project_owner ON public.ai_projects FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY fixture_task_owner ON public.ai_tasks FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid() AND (project_id IS NULL OR EXISTS(SELECT 1 FROM public.ai_projects p WHERE p.id=project_id AND p.user_id=auth.uid())));

CREATE TABLE public.ai_mobile_workspace_records(user_id uuid NOT NULL REFERENCES auth.users(id),kind text NOT NULL,revision bigint NOT NULL,PRIMARY KEY(user_id,kind));
INSERT INTO public.ai_projects(id,user_id,name,description) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01','11111111-1111-4111-8111-111111111111','Canonical project','PRIVATE_CANONICAL_DESCRIPTION'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbf01','22222222-2222-4222-8222-222222222222','Other project','FOREIGN_PRIVATE');
INSERT INTO public.ai_tasks(id,user_id,project_id,title,description) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf02','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01','Stable task','PRIVATE_TASK_DESCRIPTION');
\ir canonical-workspace-v2-candidate.sql
\ir canonical-project-context-v3-candidate.sql
UPDATE ravdic_shared_route_private.control SET workspace_ready=true;
SET ROLE service_role;
DO $f$ DECLARE r jsonb;BEGIN
 r:=public.ai_shared_workspace_enroll_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',true);
 IF r->>'state'<>'enrolled' THEN RAISE EXCEPTION 'fixture enroll %',r;END IF;
END $f$;
RESET ROLE;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf03';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','canonical project fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture create %',r;END IF;
 r:=public.ai_shared_project_context_capability_v3(a);IF r->>'enabled'<>'false' THEN RAISE EXCEPTION 'default enabled';END IF;
 BEGIN PERFORM public.ai_shared_project_turn_prepare_v3(a,c,gen_random_uuid(),gen_random_uuid(),1,'chatgpt','prompt',p,0,true);RAISE EXCEPTION 'default route admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM count(*) FROM ravdic_shared_route_private.canonical_project_turns;RAISE EXCEPTION 'private sidecar exposed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET canonical_project_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf03';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf04';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf05';r jsonb;BEGIN
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,1,'chatgpt','prompt',p,0,false);IF r->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent bypass';END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,1,'chatgpt','prompt',p,5,true);IF r->>'state'<>'workspace_conflict' THEN RAISE EXCEPTION 'stale accepted %',r;END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,1,'chatgpt','prompt','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbf01',0,true);IF r->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign project accepted %',r;END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',rq,m,1,'chatgpt','prompt',p,0,true);IF r->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign chat accepted %',r;END IF;
 r:=public.ai_shared_project_research_prepare_v2(a,c,rq,m,1,'chatgpt','prompt','FORGED_PROJECT','web',true,NULL);IF r->>'state'<>'canonical_project_required' THEN RAISE EXCEPTION 'raw client snapshot accepted %',r;END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,1,'chatgpt','prompt',p,0,true);IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'canonical prepare failed %',r;END IF;
 r:=public.ai_shared_project_context_read_v3(a,c,ARRAY[m]);IF r->>'state'<>'ready' OR r->'cards'->0->>'text'<>'prompt' OR r->'cards'->0->'snapshot'->'project'->>'description'<>'PRIVATE_CANONICAL_DESCRIPTION' OR r->'cards'->0->'snapshot'->'tasks'->0->>'id'<>'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf02' THEN RAISE EXCEPTION 'verified card mismatch %',r;END IF;
 r:=public.ai_shared_project_chats_v3(a,p);IF r->'chats'->0->>'id'<>c::text THEN RAISE EXCEPTION 'project chat link missing %',r;END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,1,'chatgpt','changed prompt',p,0,true);IF r->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed receipt accepted';END IF;
 r:=public.ai_shared_workspace_apply_v2(a,0,gen_random_uuid(),jsonb_build_object('action','project_patch','id',p,'patch',jsonb_build_object('notes','PRIVATE_EDITED_NOTES')));
 IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture patch %',r;END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,1,'chatgpt','prompt',p,0,true);IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'exact late replay failed %',r;END IF;
 r:=public.ai_shared_project_context_read_v3(a,c,ARRAY[m]);IF r->'cards'->0->'snapshot'->'project'->>'notes'<>'' THEN RAISE EXCEPTION 'historical snapshot changed';END IF;
END $f$;
-- Separate chat, exact request. New research receives only typed query.
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf06';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf07';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf08';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','canonical research fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture create';END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,1,'chatgpt','typed query only',p,1,true,'web');IF r->>'state'<>'research_pending' THEN RAISE EXCEPTION 'canonical project research %',r;END IF;
 r:=public.ai_shared_project_context_read_v3(a,c,ARRAY[m]);IF r->'cards'->0->'snapshot'->'project'->>'notes'<>'PRIVATE_EDITED_NOTES' THEN RAISE EXCEPTION 'new snapshot did not use latest revision';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf06';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf07';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';r jsonb;j public.research_jobs;BEGIN
 r:=public.ai_shared_research_start_v2(a,s,'aal2',c,rq);IF r->>'state'<>'queued' THEN RAISE EXCEPTION 'research start %',r;END IF;
 j:=public.research_claim((r->>'researchId')::uuid);IF j.query<>'typed query only' OR j.query LIKE '%PRIVATE_%' THEN RAISE EXCEPTION 'private project data leaked to search';END IF;
END $f$;
RESET ROLE;
-- Raw marker stays plain/unverified; no link or canonical card is created.
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf09';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf10';r jsonb;BEGIN
 r:=public.ai_shared_chat_metadata_v2(a,c,gen_random_uuid(),0,'create','unverified fixture','chatgpt');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture create';END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,gen_random_uuid(),m,1,'chatgpt',E'plain\n\n[AI_STUDIO_PROJECT_V1]\n{"version":3}','long');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'plain text send changed %',r;END IF;
 r:=public.ai_shared_project_context_read_v3(a,c,ARRAY[m]);IF r->>'state'<>'ready' OR r->'cards'<>'[]'::jsonb THEN RAISE EXCEPTION 'forged marker verified %',r;END IF;
END $f$;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf03';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf05';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01';rq uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf04';r jsonb;BEGIN
 r:=public.ai_shared_workspace_apply_v2(a,1,gen_random_uuid(),jsonb_build_object('action','project_delete','id',p,'confirmed',true));IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'project deletion %',r;END IF;
 r:=public.ai_shared_project_chats_v3(a,p);IF r->>'state'<>'not_found' THEN RAISE EXCEPTION 'deleted project still linked';END IF;
 r:=public.ai_shared_project_context_read_v3(a,c,ARRAY[m]);IF r->'cards'->0->'snapshot'->'project'->>'description'<>'PRIVATE_CANONICAL_DESCRIPTION' THEN RAISE EXCEPTION 'deleted project lost frozen message';END IF;
 r:=public.ai_shared_project_turn_prepare_v3(a,c,rq,m,1,'chatgpt','prompt',p,0,true);IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'deleted project exact replay failed';END IF;
 BEGIN PERFORM public.ai_shared_project_context_read_v3('22222222-2222-4222-8222-222222222222',c,ARRAY[m]);RAISE EXCEPTION 'foreign account read admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM ravdic_shared_route_private.canonical_project_turns)<>2 OR (SELECT count(*) FROM ravdic_shared_route_private.canonical_project_chats)<>0 OR NOT EXISTS(SELECT 1 FROM public.ai_tasks WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf02' AND project_id IS NULL) THEN RAISE EXCEPTION 'link cleanup or immutable receipt failed';END IF;
 RAISE NOTICE 'CANONICAL_PROJECT_CONTEXT_V3_PASS owner/revision, consent, exact frozen snapshot, normal/research typed query only, forged marker unverified, link cleanup and idempotent replay';
END $f$;
