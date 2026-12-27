-- Scratch only: no real histories, accounts or provider requests.
DO $$ BEGIN IF current_database()<>'sync_fixture' THEN RAISE EXCEPTION 'fixture only';END IF;END $$;
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $$
DECLARE a uuid:='11111111-1111-4111-8111-111111111111'; b uuid:='22222222-2222-4222-8222-222222222222';
 payload jsonb:='{"title":"Synthetic","model":"Grok 4.6","model_id":"grok-4-6","messages":["first","answer"],"roles":["user","assistant"],"pinned":true,"archived":false}';
 old_id uuid; second_id uuid; before_count int; r jsonb;
BEGIN
 SELECT count(*) INTO before_count FROM public.ai_chats;
 IF public.ai_mobile_chat_snapshot_capabilities_v1(a)->>'version'<>'1' THEN RAISE EXCEPTION 'capabilities'; END IF;
 IF public.ai_mobile_chat_snapshot_write_v1(a,'local-1',payload,false)->>'status'<>'consent_required' THEN RAISE EXCEPTION 'consent';END IF;
 IF public.ai_mobile_chat_snapshot_write_v1(a,'local-1',payload||'{"attachments":[]}'::jsonb,true)->>'status'<>'invalid' THEN RAISE EXCEPTION 'attachments accepted';END IF;
 IF public.ai_mobile_chat_snapshot_write_v1(a,'mobile-cloud-1',payload,true)->>'status'<>'invalid' THEN RAISE EXCEPTION 're-upload of restored copy';END IF;
 r:=public.ai_mobile_chat_snapshot_write_v1(a,'local-1',payload,true);IF r->>'status'<>'created' THEN RAISE EXCEPTION 'create';END IF;old_id:=(r->>'id')::uuid;
 r:=public.ai_mobile_chat_snapshot_write_v1(a,'local-1',payload,true);IF r->>'status'<>'replayed' OR (r->>'id')::uuid<>old_id THEN RAISE EXCEPTION 'replay';END IF;
 r:=public.ai_mobile_chat_snapshot_write_v1(a,'local-1',payload||'{"model_id":"grok-4-1","model":"Grok 4.1"}'::jsonb,true);
 IF r->>'status'<>'created' THEN RAISE EXCEPTION 'revision';END IF;second_id:=(r->>'id')::uuid;
 IF second_id=old_id THEN RAISE EXCEPTION 'overwrite';END IF;
 IF public.ai_mobile_chat_snapshot_get_v1(a,old_id)->'payload'<>payload THEN RAISE EXCEPTION 'payload loss';END IF;
 IF public.ai_mobile_chat_snapshot_get_v1(a,second_id)->'payload'->>'model_id'<>'grok-4-1' THEN RAISE EXCEPTION 'retired id substituted';END IF;
 IF jsonb_array_length(public.ai_mobile_chat_snapshot_list_v1(a))<>2 THEN RAISE EXCEPTION 'list';END IF;
 IF (SELECT count(*) FROM public.ai_chats)<>before_count THEN RAISE EXCEPTION 'legacy chat changed';END IF;
 BEGIN PERFORM public.ai_mobile_chat_snapshot_write_v1(b,'foreign',payload,true);RAISE EXCEPTION 'foreign write';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.ai_mobile_chat_snapshot_get_v1(b,old_id);RAISE EXCEPTION 'mismatch read';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM count(*) FROM public.ai_mobile_chat_snapshots;RAISE EXCEPTION 'direct read';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 IF public.ai_mobile_chat_snapshot_get_v1(b,old_id)->>'status'<>'not_found' OR jsonb_array_length(public.ai_mobile_chat_snapshot_list_v1(b))<>0 THEN RAISE EXCEPTION 'cross-account leakage';END IF;
END; $$;
ROLLBACK;
