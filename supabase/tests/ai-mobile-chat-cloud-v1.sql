-- Scratch only. No real users or storage writes.
DO $$ BEGIN IF current_database()<>'sync_fixture' THEN RAISE EXCEPTION 'fixture only';END IF;END $$;
CREATE SCHEMA IF NOT EXISTS storage;
CREATE TABLE IF NOT EXISTS storage.objects(bucket_id text NOT NULL,name text NOT NULL);
BEGIN;
INSERT INTO public.ai_chats(id,user_id,title,model) VALUES('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111','Fixture attachment','chatgpt');
INSERT INTO storage.objects(bucket_id,name) VALUES('chat-attachments','11111111-1111-4111-8111-111111111111/chat/33333333-3333-4333-8333-333333333333/44444444-4444-4444-8444-444444444444.txt');
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $$
DECLARE a uuid:='11111111-1111-4111-8111-111111111111'; b uuid:='22222222-2222-4222-8222-222222222222';
 p jsonb:='{"title":"Synthetic","model":"Grok 4.6","model_id":"grok-4-6","messages":["prompt"],"roles":["user"],"pinned":false,"archived":false,"uncertain":true,"error":null,"attachments":[]}';
 p2 jsonb; r jsonb;
BEGIN
 IF public.ai_mobile_chat_cloud_capabilities_v1(a)->>'cloud_current'<>'true' THEN RAISE EXCEPTION 'capability';END IF;
 r:=public.ai_mobile_chat_cloud_write_v1(a,'chat-1',0,p,false,false);
 IF r->>'status'<>'saved' OR r->>'revision'<>'1' THEN RAISE EXCEPTION 'create';END IF;
 IF public.ai_mobile_chat_cloud_write_v1(a,'chat-1',0,p,false,false)->>'status'<>'replayed' THEN RAISE EXCEPTION 'ambiguous idempotency';END IF;
 p2:=p||'{"messages":["prompt","answer"],"roles":["user","assistant"],"uncertain":false}'::jsonb;
 IF public.ai_mobile_chat_cloud_write_v1(a,'chat-1',0,p2,false,false)->>'status'<>'conflict' THEN RAISE EXCEPTION 'stale overwrite';END IF;
 r:=public.ai_mobile_chat_cloud_write_v1(a,'chat-1',1,p2,false,false);
 IF r->>'status'<>'saved' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'answer save';END IF;
 IF public.ai_mobile_chat_cloud_list_v1(a)->'rows'->0->'payload'<>p2 THEN RAISE EXCEPTION 'restore exact';END IF;
 IF public.ai_mobile_chat_cloud_write_v1(a,'chat-1',2,NULL,true,false)->>'status'<>'consent_required' THEN RAISE EXCEPTION 'unconfirmed delete';END IF;
 IF public.ai_mobile_chat_cloud_write_v1(a,'chat-1',1,NULL,true,true)->>'status'<>'conflict' THEN RAISE EXCEPTION 'stale delete';END IF;
 IF public.ai_mobile_chat_cloud_write_v1(a,'33333333-3333-4333-8333-333333333333',0,NULL,true,true)->>'status'<>'attachments_remaining' THEN RAISE EXCEPTION 'storage orphan permitted';END IF;
 BEGIN PERFORM public.ai_mobile_chat_cloud_write_v1(b,'chat-1',0,p,false,false);RAISE EXCEPTION 'foreign write';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM count(*) FROM public.ai_mobile_chat_records;RAISE EXCEPTION 'direct read';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 IF jsonb_array_length(public.ai_mobile_chat_cloud_list_v1(b)->'rows')<>0 THEN RAISE EXCEPTION 'cross-account read';END IF;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 r:=public.ai_mobile_chat_cloud_write_v1(a,'chat-1',2,NULL,true,true);
 IF r->>'status'<>'saved' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'cloud delete';END IF;
 r:=public.ai_mobile_chat_cloud_list_v1(a)->'rows'->0;
 IF r->>'deleted'<>'true' OR r->'payload'<>'null'::jsonb THEN RAISE EXCEPTION 'tombstone contains content';END IF;
 IF public.ai_mobile_chat_cloud_write_v1(a,'chat-1',2,p2,false,false)->>'status'<>'deleted' THEN RAISE EXCEPTION 'resurrection';END IF;
END;$$;
ROLLBACK;
