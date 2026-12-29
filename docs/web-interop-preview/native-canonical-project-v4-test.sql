\set ON_ERROR_STOP on
\ir shared-native-multi-research-history-test.sql
CREATE TABLE public.ai_projects(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,name text NOT NULL,description text NOT NULL DEFAULT '',state text NOT NULL DEFAULT 'В работе',icon text NOT NULL DEFAULT '✧',color text NOT NULL DEFAULT 'purple-bg',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.ai_tasks(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,project_id uuid REFERENCES public.ai_projects(id) ON DELETE SET NULL,title text NOT NULL,description text NOT NULL DEFAULT '',done boolean NOT NULL DEFAULT false,tag text NOT NULL DEFAULT 'Новая',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.ai_projects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_tasks ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ai_projects,public.ai_tasks TO authenticated,service_role;
CREATE POLICY fixture_project_owner ON public.ai_projects FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY fixture_task_owner ON public.ai_tasks FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid() AND (project_id IS NULL OR EXISTS(SELECT 1 FROM public.ai_projects p WHERE p.id=project_id AND p.user_id=auth.uid())));

CREATE TABLE public.ai_mobile_workspace_records(user_id uuid NOT NULL REFERENCES auth.users(id),kind text NOT NULL,revision bigint NOT NULL,PRIMARY KEY(user_id,kind));
INSERT INTO public.ai_projects(id,user_id,name,description) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01','11111111-1111-4111-8111-111111111111','Multi project','PRIVATE_NATIVE_PROJECT'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbd01','22222222-2222-4222-8222-222222222222','Other project','FOREIGN_NATIVE_PROJECT');
INSERT INTO public.ai_tasks(id,user_id,project_id,title,description) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01','Stable native task','private task');
CREATE ROLE ravdic_shared_writer NOLOGIN NOINHERIT NOBYPASSRLS;
\ir canonical-workspace-v2-candidate.sql
\i /tmp/ravdic-canonical-project-helper.sql
\ir native-canonical-project-v4-candidate.sql
\i /tmp/ravdic-native-project-snapshot-create.sql
UPDATE ravdic_shared_route_private.control SET workspace_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';p jsonb:=current_setting('fixture.native_research_plan')::jsonb;x jsonb;BEGIN
 x:=public.ai_shared_workspace_enroll_v2(a,s,'aal2',true);IF x->>'state'<>'enrolled' THEN RAISE EXCEPTION 'fixture enroll %',x;END IF;
 x:=public.multi_041_project_capabilities_v4(a,s,'aal2');IF x->>'nativeProject'<>'false' THEN RAISE EXCEPTION 'default enabled';END IF;
 BEGIN PERFORM public.multi_041_create_project_v4(a,s,'aal2',gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01',0,p,NULL,NULL,true);RAISE EXCEPTION 'disabled native project create';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET native_project_ready=true,native_multi_research_ready=true,native_multi_research_answers_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad04';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad05';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';plan jsonb:=current_setting('fixture.native_research_plan')::jsonb||jsonb_build_object('prompt','typed native question');x jsonb;BEGIN
 PERFORM set_config('fixture.native_project_plan',plan::text,false);
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,0,plan,NULL,NULL,false);IF x->>'state'<>'consent_required' THEN RAISE EXCEPTION 'consent bypass';END IF;
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,5,plan,NULL,NULL,true);IF x->>'state'<>'workspace_conflict' THEN RAISE EXCEPTION 'stale revision admitted %',x;END IF;
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbd01',0,plan,NULL,NULL,true);IF x->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign project admitted %',x;END IF;
 BEGIN PERFORM public.multi_041_create_project_v4(a,gen_random_uuid(),'aal2',c,b,r,p,0,plan,NULL,NULL,true);RAISE EXCEPTION 'wrong session';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,0,plan||jsonb_build_object('projectContext','forged'),NULL,NULL,true);IF x->>'state'<>'invalid' THEN RAISE EXCEPTION 'raw context admitted';END IF;
 BEGIN PERFORM public.multi_041_create(a,c,b,r,plan||jsonb_build_object('projectContext','forged'));RAISE EXCEPTION 'raw service context admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_create_research_v2(a,s,'aal2',c,b,r,NULL,plan||jsonb_build_object('projectContext','forged'),'typed native question','web',true);RAISE EXCEPTION 'raw research context admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,0,plan,NULL,NULL,true);IF x->>'state'<>'created' THEN RAISE EXCEPTION 'native project create %',x;END IF;
 IF NOT EXISTS(SELECT 1 FROM public.multi_041_restore_project_v4(a,s,'aal2',c,b,NULL,20) WHERE role='user' AND content='typed native question' AND project_context->'project'->>'description'='PRIVATE_NATIVE_PROJECT' AND project_context->'tasks'->0->>'id'='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad02') THEN RAISE EXCEPTION 'verified restored project absent';END IF;
 BEGIN PERFORM public.multi_041_restore(a,c,b,NULL,20);RAISE EXCEPTION 'old restore silently stripped project';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_restore_rich_v2(a,c,b,NULL,20);RAISE EXCEPTION 'rich restore stripped project';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_restore_research_v3(a,s,'aal2',c,b,NULL,20);RAISE EXCEPTION 'research restore stripped project';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN UPDATE public.multi_rounds rr SET plan=rr.plan-'projectContext' WHERE rr.id=r;RAISE EXCEPTION 'plan mutable';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN UPDATE public.multi_memory_messages SET content='changed' WHERE round_id=r;RAISE EXCEPTION 'typed message mutable';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';x jsonb;BEGIN
 x:=public.ai_shared_project_multi_chats_v4(a,p);IF x->'chats'->0->>'chatId'<>'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03' THEN RAISE EXCEPTION 'linked native chat missing %',x;END IF;
 x:=public.ai_shared_workspace_apply_v2(a,0,gen_random_uuid(),jsonb_build_object('action','project_patch','id',p,'patch',jsonb_build_object('notes','updated private note')));IF x->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture patch %',x;END IF;
 BEGIN PERFORM public.multi_041_restore_project_v4(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad04',NULL,20);RAISE EXCEPTION 'direct client restore exposed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad04';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad05';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';plan jsonb:=current_setting('fixture.native_project_plan')::jsonb;x jsonb;BEGIN
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,0,plan,NULL,NULL,true);IF x->>'state'<>'replayed' THEN RAISE EXCEPTION 'late replay changed %',x;END IF;
 x:=public.multi_041_create_project_v4(a,s,'aal2',c,b,r,p,1,plan,NULL,NULL,true);IF x->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed replay';END IF;
END $f$;
RESET ROLE;
UPDATE public.multi_rounds SET status='stopped' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad05';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';plan jsonb:=current_setting('fixture.native_project_plan')::jsonb;BEGIN
 PERFORM public.multi_041_create(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad04','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad06',plan||jsonb_build_object('prompt','next independent question','sharePreviousRounds',true));
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.multi_rounds r,jsonb_array_elements(r.previous) x WHERE r.id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad06' AND x->>'text'='typed native question' AND x->'project_context'->'project'->>'description'='PRIVATE_NATIVE_PROJECT' AND x->'project_context'->'project'->>'notes'='') THEN RAISE EXCEPTION 'previous project context lost or rewritten';END IF;
 IF EXISTS(SELECT 1 FROM ravdic_shared_route_private.native_project_intents) THEN RAISE EXCEPTION 'temporary intent retained';END IF;
END $f$;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad01';x jsonb;BEGIN
 x:=public.ai_shared_workspace_apply_v2(a,1,gen_random_uuid(),jsonb_build_object('action','project_delete','id',p,'confirmed',true));IF x->>'state'<>'saved' THEN RAISE EXCEPTION 'fixture deletion %',x;END IF;
 x:=public.ai_shared_project_multi_chats_v4(a,p);IF x->>'state'<>'not_found' THEN RAISE EXCEPTION 'deleted project linked';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad03';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaad04';BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.multi_041_restore_project_v4(a,s,'aal2',c,b,NULL,20) WHERE project_context->'project'->>'description'='PRIVATE_NATIVE_PROJECT') THEN RAISE EXCEPTION 'deleted project lost frozen history';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM ravdic_shared_route_private.native_project_bindings)<>1 OR (SELECT count(*) FROM ravdic_shared_route_private.native_project_links)<>0 THEN RAISE EXCEPTION 'snapshot or link invariant';END IF;
 RAISE NOTICE 'NATIVE_CANONICAL_PROJECT_V4_PASS exact verified project revision, old direct/restore denied, immutable historical context, replay and linked project deletion';
END $f$;
