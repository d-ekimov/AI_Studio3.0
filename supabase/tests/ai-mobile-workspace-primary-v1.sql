-- Scratch only; old web tables are untouched, all synthetic rows roll back.
DO $$ BEGIN IF current_database()<>'sync_fixture' THEN RAISE EXCEPTION 'fixture only';END IF;END $$;
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $$
DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:='22222222-2222-4222-8222-222222222222';
 m1 uuid:=gen_random_uuid();m2 uuid:=gen_random_uuid();m3 uuid:=gen_random_uuid();
 p jsonb:='[{"id":"synthetic-p","name":"Project","description":"Description","notes":"Note","instructions":"Instruction","archived":false,"tasks":[{"name":"Task","done":true,"priority":3,"deadline":"2027-01-03"}]}]';
 t jsonb:='{"names":["First","Second"],"done":[0]}';r jsonb;
BEGIN
 IF public.ai_mobile_workspace_read_v1(a,'projects')->>'status'<>'missing' THEN RAISE EXCEPTION 'empty';END IF;
 r:=public.ai_mobile_workspace_write_v1(a,'projects',0,m1,p);
 IF r->>'status'<>'saved' OR r->>'revision'<>'1' OR r->'payload'<>p THEN RAISE EXCEPTION 'create loss';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'projects',0,m1,p)->>'revision'<>'1' THEN RAISE EXCEPTION 'replay';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'projects',0,m2,'[]')->>'status'<>'conflict' THEN RAISE EXCEPTION 'stale delete';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'projects',1,m1,'[]')->>'status'<>'conflict' THEN RAISE EXCEPTION 'mutation replay mismatch';END IF;
 IF public.ai_mobile_workspace_read_v1(a,'projects')->'payload'<>p THEN RAISE EXCEPTION 'second device';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'projects',1,m2,'[]')->>'revision'<>'2' THEN RAISE EXCEPTION 'delete';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'projects',1,m3,p)->>'status'<>'conflict' OR public.ai_mobile_workspace_read_v1(a,'projects')->'payload'<>'[]'::jsonb THEN RAISE EXCEPTION 'resurrection';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'tasks',0,m1,t)->'payload'<>t THEN RAISE EXCEPTION 'task create';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'tasks',1,m2,'{"names":["x"],"done":[1]}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'invalid task';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'projects',2,m3,'[{"id":"bad"}]')->>'status'<>'invalid' THEN RAISE EXCEPTION 'invalid project';END IF;
 BEGIN PERFORM public.ai_mobile_workspace_read_v1(b,'projects');RAISE EXCEPTION 'foreign read';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_mobile_workspace_write_v1(b,'tasks',0,m1,t);RAISE EXCEPTION 'foreign write';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM count(*) FROM public.ai_mobile_workspace_records;RAISE EXCEPTION 'direct table read';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 BEGIN PERFORM public.ai_mobile_workspace_read_v1(b,'projects');RAISE EXCEPTION 'MFA bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('request.jwt.claims','{"aal":"aal2"}',true);
 IF public.ai_mobile_workspace_read_v1(b,'projects')->>'status'<>'missing' OR public.ai_mobile_workspace_read_v1(b,'tasks')->>'status'<>'missing' THEN RAISE EXCEPTION 'account B leak';END IF;
END;$$;
ROLLBACK;
