DO $$ BEGIN IF current_database()<>'sync_fixture' THEN RAISE EXCEPTION 'fixture only';END IF;END $$;
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $$
DECLARE a uuid:='11111111-1111-4111-8111-111111111111';b uuid:='22222222-2222-4222-8222-222222222222';
 p jsonb:='[{"modelId":"grok-4-6","name":"Synthetic","role":"Role","tone":"Tone","instructions":"Instructions","length":"long","avatar":"star"}]';m uuid:=gen_random_uuid();
BEGIN
 IF public.ai_mobile_workspace_write_v1(a,'templates',0,m,p)->'payload'<>p OR public.ai_mobile_workspace_read_v1(a,'templates')->'payload'<>p THEN RAISE EXCEPTION 'template restore';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'templates',1,gen_random_uuid(),jsonb_build_array((p->0)||'{"privateMemory":"private"}'::jsonb))->>'status'<>'invalid' THEN RAISE EXCEPTION 'private memory accepted';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'templates',1,gen_random_uuid(),p||p)->>'status'<>'invalid' THEN RAISE EXCEPTION 'duplicate template';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'templates',0,gen_random_uuid(),'[]')->>'status'<>'conflict' THEN RAISE EXCEPTION 'stale overwrite';END IF;
 IF public.ai_mobile_workspace_write_v1(a,'templates',1,gen_random_uuid(),'[]')->>'status'<>'saved' THEN RAISE EXCEPTION 'template delete';END IF;
 BEGIN PERFORM public.ai_mobile_workspace_read_v1(b,'templates');RAISE EXCEPTION 'foreign read';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);PERFORM set_config('request.jwt.claims','{"aal":"aal2"}',true);
 IF public.ai_mobile_workspace_read_v1(b,'templates')->>'status'<>'missing' THEN RAISE EXCEPTION 'cross-account leak';END IF;
END;$$;
ROLLBACK;