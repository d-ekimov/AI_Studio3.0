\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
INSERT INTO auth.users VALUES('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222'),('33333333-3333-4333-8333-333333333333');
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $f$ SELECT nullif(current_setting('fixture.requester',true),'')::uuid $f$;
GRANT USAGE ON SCHEMA auth TO authenticated,service_role;
CREATE SCHEMA ravdic_shared_route_private;
CREATE TABLE ravdic_shared_route_private.control(singleton boolean PRIMARY KEY,mode text NOT NULL);
INSERT INTO ravdic_shared_route_private.control VALUES(true,'pilot');
GRANT USAGE ON SCHEMA ravdic_shared_route_private TO authenticated,service_role;
CREATE FUNCTION ravdic_shared_route_private.assert_prepare_owner(p_expected uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN IF p_expected IS DISTINCT FROM auth.uid() OR current_setting('fixture.valid_session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501';END IF;RETURN p_expected;END $f$;
CREATE FUNCTION ravdic_shared_route_private.assert_service_claim_owner(p_owner uuid,p_session uuid,p_aal text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN IF NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p_owner) OR p_session IS DISTINCT FROM 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81'::uuid OR p_aal IS DISTINCT FROM 'aal2' THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501';END IF;END $f$;
CREATE FUNCTION public.ai_mobile_chat_cloud_authorized_v1(p_expected_user uuid) RETURNS boolean LANGUAGE sql STABLE AS $f$ SELECT p_expected_user=auth.uid() AND current_setting('fixture.valid_session',true)='yes' $f$;
-- Exact old public column shapes and FK behavior from metadata, no real rows.
CREATE TABLE public.ai_projects(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,name text NOT NULL,description text NOT NULL DEFAULT '',state text NOT NULL DEFAULT 'В работе',icon text NOT NULL DEFAULT '✧',color text NOT NULL DEFAULT 'purple-bg',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.ai_tasks(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,project_id uuid REFERENCES public.ai_projects(id) ON DELETE SET NULL,title text NOT NULL,description text NOT NULL DEFAULT '',done boolean NOT NULL DEFAULT false,tag text NOT NULL DEFAULT 'Новая',created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.ai_projects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_tasks ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.ai_projects,public.ai_tasks TO authenticated,service_role;
CREATE POLICY fixture_project_owner ON public.ai_projects FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());
CREATE POLICY fixture_task_owner ON public.ai_tasks FOR ALL TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid() AND (project_id IS NULL OR EXISTS(SELECT 1 FROM public.ai_projects p WHERE p.id=project_id AND p.user_id=auth.uid())));
INSERT INTO public.ai_projects(id,user_id,name,description,state,icon,color) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01','11111111-1111-4111-8111-111111111111','Existing web project','Existing desc','Идея','✦','blue-bg'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01','22222222-2222-4222-8222-222222222222','Other project','other','В работе','✧','purple-bg');
INSERT INTO public.ai_tasks(id,user_id,title,description,tag) VALUES('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02','11111111-1111-4111-8111-111111111111','Same title','task note','Existing tag'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb02','22222222-2222-4222-8222-222222222222','Other task','','Other');
\ir ../../supabase/drafts/ai-mobile-workspace-primary-v1.sql
\ir ../../supabase/drafts/ai-mobile-workspace-templates-v1.sql
INSERT INTO public.ai_mobile_workspace_records(user_id,kind,revision,mutation_id,payload) VALUES('33333333-3333-4333-8333-333333333333','tasks',1,gen_random_uuid(),'{"names":["existing mobile"],"done":[]}');
\ir canonical-workspace-v2-candidate.sql
\i /tmp/ravdic-workspace-read-write-v2-fixture.sql
SET ROLE service_role;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.ai_shared_workspace_enroll_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',true);IF x->>'state'<>'not_enabled' THEN RAISE EXCEPTION 'default activation permitted';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET workspace_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';x jsonb;BEGIN
 x:=public.ai_shared_workspace_enroll_v2(a,s,'aal2',false);IF x->>'state'<>'not_enabled' THEN RAISE EXCEPTION 'consent bypass';END IF;
 BEGIN PERFORM public.ai_shared_workspace_enroll_v2(a,gen_random_uuid(),'aal2',true);RAISE EXCEPTION 'wrong session';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.ai_shared_workspace_enroll_v2('33333333-3333-4333-8333-333333333333',s,'aal2',true);IF x->>'state'<>'legacy_mobile_review_required' THEN RAISE EXCEPTION 'existing mobile not reviewed';END IF;
 x:=public.ai_shared_workspace_enroll_v2(a,s,'aal2',true);IF x->>'state'<>'enrolled' THEN RAISE EXCEPTION 'enrollment failed %',x;END IF;
END $f$;
RESET ROLE;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';p uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01';t uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02';p2 uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa03';t2 uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa90';x jsonb;op jsonb;BEGIN
 x:=public.ai_shared_workspace_read_v2(a);IF x->>'revision'<>'0' OR x->'payload'->'projects'->0->>'id'<>p::text OR x->'payload'->'tasks'->0->>'id'<>t::text OR x->'payload'->'projects'->0->>'icon'<>'✦' THEN RAISE EXCEPTION 'existing web source not canonical %',x;END IF;
 BEGIN UPDATE public.ai_projects SET name='legacy stale' WHERE id=p;RAISE EXCEPTION 'old web write permitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 x:=public.ai_mobile_workspace_read_v1(a,'tasks');IF x->>'status'<>'shared_workspace_v2_required' THEN RAISE EXCEPTION 'old mobile read silently diverged';END IF;
 x:=public.ai_mobile_workspace_write_v1(a,'tasks',0,gen_random_uuid(),'{"names":["stale"],"done":[]}');IF x->>'status'<>'shared_workspace_v2_required' THEN RAISE EXCEPTION 'old mobile write permitted';END IF;
 op:=jsonb_build_object('action','project_patch','id',p,'patch',jsonb_build_object('notes','Mobile notes','instructions','Keep detailed','archived',true));
 x:=public.ai_shared_workspace_apply_v2(a,0,m,op);IF x->>'state'<>'saved' OR x->>'revision'<>'1' OR x->'payload'->'projects'->0->>'description'<>'Existing desc' OR x->'payload'->'projects'->0->>'state'<>'Идея' THEN RAISE EXCEPTION 'mobile patch lost web fields %',x;END IF;
 x:=public.ai_shared_workspace_apply_v2(a,0,m,op);IF x->>'state'<>'replayed' OR x->>'revision'<>'1' THEN RAISE EXCEPTION 'exact mutation replay';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,0,m,jsonb_build_object('action','project_patch','id',p,'patch',jsonb_build_object('name','different')));IF x->>'state'<>'request_conflict' THEN RAISE EXCEPTION 'changed receipt reused';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,0,gen_random_uuid(),op);IF x->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale client overwrote';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,1,gen_random_uuid(),jsonb_build_object('action','project_create','id',p2,'patch',jsonb_build_object('name','New from web','description','second')));IF x->>'state'<>'saved' THEN RAISE EXCEPTION 'project create %',x;END IF;
 x:=public.ai_shared_workspace_apply_v2(a,2,gen_random_uuid(),jsonb_build_object('action','task_create','id',t2,'patch',jsonb_build_object('title','Same title','projectId',p2,'priority',3,'deadline','2027-01-03','done',true)));IF x->>'state'<>'saved' THEN RAISE EXCEPTION 'task create %',x;END IF;
 x:=public.ai_shared_workspace_apply_v2(a,3,gen_random_uuid(),jsonb_build_object('action','task_patch','id',t,'patch',jsonb_build_object('projectId','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01')));IF x->>'state'<>'reference_conflict' THEN RAISE EXCEPTION 'foreign project link admitted';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,3,gen_random_uuid(),jsonb_build_object('action','task_patch','id',t,'patch',jsonb_build_object('projectId',p2,'done',true,'priority',2,'deadline','2027-02-01')));IF x->>'state'<>'saved' THEN RAISE EXCEPTION 'move task %',x;END IF;
 x:=public.ai_shared_workspace_apply_v2(a,4,gen_random_uuid(),jsonb_build_object('action','task_reorder','projectId',p2,'ids',jsonb_build_array(t,t2)));IF x->>'state'<>'saved' THEN RAISE EXCEPTION 'stable task order %',x;END IF;
 x:=public.ai_shared_workspace_apply_v2(a,5,gen_random_uuid(),jsonb_build_object('action','task_reorder','projectId',p2,'ids',jsonb_build_array(t)));IF x->>'state'<>'reference_conflict' THEN RAISE EXCEPTION 'partial reorder permitted';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,5,gen_random_uuid(),jsonb_build_object('action','project_delete','id',p2,'confirmed',false));IF x->>'state'<>'consent_required' THEN RAISE EXCEPTION 'destructive without consent';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,5,gen_random_uuid(),jsonb_build_object('action','project_delete','id',p2,'confirmed',true));IF x->>'state'<>'saved' OR jsonb_array_length(x->'payload'->'tasks')<>2 THEN RAISE EXCEPTION 'delete failed or lost linked tasks %',x;END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(x->'payload'->'tasks') q WHERE q->'projectId'<>'null'::jsonb) THEN RAISE EXCEPTION 'project task not detached';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,6,gen_random_uuid(),jsonb_build_object('action','project_create','id',p2,'patch',jsonb_build_object('name','resurrect')));IF x->>'state'<>'gone' THEN RAISE EXCEPTION 'tombstone ignored';END IF;
 x:=public.ai_shared_workspace_apply_v2(a,6,gen_random_uuid(),jsonb_build_object('action','task_delete','id',t,'confirmed',true));IF x->>'state'<>'saved' OR jsonb_array_length(x->'payload'->'tasks')<>1 THEN RAISE EXCEPTION 'exact task deletion %',x;END IF;
 x:=public.ai_shared_workspace_apply_v2(a,0,m,op);IF x->>'state'<>'replayed' OR x->>'appliedRevision'<>'1' OR x->>'revision'<>'7' THEN RAISE EXCEPTION 'old receipt replay modified current state';END IF;
 BEGIN PERFORM public.ai_shared_workspace_read_v2('22222222-2222-4222-8222-222222222222');RAISE EXCEPTION 'foreign read admitted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
SELECT set_config('fixture.requester','22222222-2222-4222-8222-222222222222',false);
SET ROLE authenticated;
UPDATE public.ai_projects SET description='Other updated' WHERE id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01';
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET workspace_ready=false;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false);
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN UPDATE public.ai_tasks SET title='old stale' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04';RAISE EXCEPTION 'disabling feature unsealed old client';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_shared_workspace_read_v2('11111111-1111-4111-8111-111111111111');RAISE EXCEPTION 'disabled workspace route';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN
 IF (SELECT count(*) FROM ravdic_shared_route_private.workspace_tombstones WHERE user_id='11111111-1111-4111-8111-111111111111')<>2 OR (SELECT count(*) FROM public.ai_projects WHERE user_id='11111111-1111-4111-8111-111111111111')<>1 OR NOT EXISTS(SELECT 1 FROM public.ai_tasks WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04' AND title='Same title' AND priority=3 AND deadline='2027-01-03' AND done) OR NOT EXISTS(SELECT 1 FROM public.ai_projects WHERE id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbb01' AND description='Other updated') THEN RAISE EXCEPTION 'workspace invariants not retained';END IF;
 RAISE NOTICE 'SHARED_WORKSPACE_V2_PASS existing web rows, one owner-scoped revision, stable project/task identities, CAS, exact move/reorder/delete, tombstones, legacy fenced, other owner unchanged';
END $f$;
