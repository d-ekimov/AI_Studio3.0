\set ON_ERROR_STOP on
\ir shared-rich-context-test.sql
\ir chat-memory-linear-fixture.sql
GRANT EXECUTE ON FUNCTION public.ai_chat_memory_read_v1(uuid,uuid),public.ai_chat_memory_change_v1(uuid,uuid,uuid,bigint,text,boolean,uuid,text,text,boolean) TO authenticated;
UPDATE ravdic_shared_route_private.control SET mode='draining';
INSERT INTO public.ai_chats(id,user_id,title,model,created_at,updated_at) VALUES
 ('cccccccc-cccc-4ccc-8ccc-ccccccccccc1','11111111-1111-4111-8111-111111111111','Memory linear fixture','chatgpt',now()-interval '2 days',now()),
 ('cccccccc-cccc-4ccc-8ccc-ccccccccccc2','22222222-2222-4222-8222-222222222222','Foreign fixture','chatgpt',now()-interval '2 days',now());
INSERT INTO ravdic_shared_route_private.heads(user_id,chat_id,revision,state) VALUES
 ('11111111-1111-4111-8111-111111111111','cccccccc-cccc-4ccc-8ccc-ccccccccccc1',1201,'active'),
 ('22222222-2222-4222-8222-222222222222','cccccccc-cccc-4ccc-8ccc-ccccccccccc2',3,'active');
CREATE TEMP TABLE mem_pairs AS SELECT i,gen_random_uuid() rq,gen_random_uuid() u,gen_random_uuid() a,
 CASE WHEN i=1 THEN 'Сохранённый код маяка NEBULA: зелёный маркер 742.' ELSE 'Обычный старый диалог номер '||i END question,
 CASE WHEN i=1 THEN 'Исторический ответ: маркер NEBULA 742.' ELSE 'Обычный ответ номер '||i END answer
 FROM generate_series(1,600) i;
INSERT INTO public.ai_messages(id,chat_id,role,content,created_at,attachments,citations)
SELECT u,'cccccccc-cccc-4ccc-8ccc-ccccccccccc1'::uuid,'user',question,now()-interval '1 day'+i*interval '2 second','[]'::jsonb,'[]'::jsonb FROM mem_pairs
UNION ALL SELECT a,'cccccccc-cccc-4ccc-8ccc-ccccccccccc1'::uuid,'assistant',answer,now()-interval '1 day'+i*interval '2 second'+interval '1 second','[]'::jsonb,'[]'::jsonb FROM mem_pairs;
INSERT INTO ravdic_shared_route_private.turns(user_id,request_id,chat_id,user_message_id,assistant_message_id,model,response_length,base_revision,prepared_revision,prompt_digest,context_digest,state,claim_id,response_digest,settled_revision)
SELECT '11111111-1111-4111-8111-111111111111',rq,'cccccccc-cccc-4ccc-8ccc-ccccccccccc1',u,a,'chatgpt','medium',i*2-1,i*2,sha256(convert_to(question,'UTF8')),sha256(convert_to('fixture','UTF8')),'settled',gen_random_uuid(),sha256(convert_to(answer,'UTF8')),i*2+1 FROM mem_pairs;
INSERT INTO public.ai_messages(id,chat_id,role,content,created_at,attachments,citations) VALUES
 ('cccccccc-cccc-4ccc-8ccc-cccccccccc11','cccccccc-cccc-4ccc-8ccc-ccccccccccc2','user','NEBULA чужой секрет не должен попасть',now(),'[]','[]');
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';r jsonb;BEGIN
 IF public.ai_chat_memory_read_v1(a,c)->>'state'<>'disabled' THEN RAISE EXCEPTION 'default enabled';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET chat_memory_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';rq uuid:='cccccccc-cccc-4ccc-8ccc-cccccccccc21';note uuid:='cccccccc-cccc-4ccc-8ccc-cccccccccc22';r jsonb;BEGIN
 r:=public.ai_chat_memory_read_v1(a,c);IF r->>'state'<>'ok' OR r->>'linearProven'<>'true' OR r->>'contextReady'<>'false' THEN RAISE EXCEPTION 'linear proof/read %',r;END IF;
 IF public.ai_chat_memory_read_v1(a,'cccccccc-cccc-4ccc-8ccc-ccccccccccc2')->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign chat read';END IF;
 IF public.ai_chat_memory_change_v1(a,c,gen_random_uuid(),1201,'enable',false)->>'state'<>'invalid' THEN RAISE EXCEPTION 'unconfirmed enable';END IF;
 r:=public.ai_chat_memory_change_v1(a,c,rq,1201,'enable',true);IF r->>'state'<>'saved' OR r->>'revision'<>'1202' THEN RAISE EXCEPTION 'enable %',r;END IF;
 IF public.ai_chat_memory_change_v1(a,c,rq,1201,'enable',true)->>'state'<>'replayed' THEN RAISE EXCEPTION 'replay changed';END IF;
 r:=public.ai_chat_memory_change_v1(a,c,gen_random_uuid(),1202,'upsert',true,note,'summary','Явная пользовательская память: NEBULA — зелёный.',true);IF r->>'state'<>'saved' OR r->>'revision'<>'1203' THEN RAISE EXCEPTION 'note %',r;END IF;
 IF jsonb_array_length(public.ai_chat_memory_read_v1(a,c)->'notes')<>1 THEN RAISE EXCEPTION 'note missing';END IF;
 IF public.ai_chat_memory_change_v1(a,c,gen_random_uuid(),1202,'upsert',true,note,'summary','stale edit',true)->>'state'<>'conflict' THEN RAISE EXCEPTION 'stale edit accepted';END IF;
END $f$;
RESET ROLE;
-- Context still disabled despite user's explicit setting: no hidden addition.
DO $f$ BEGIN IF ravdic_chat_memory_private.context_enabled('11111111-1111-4111-8111-111111111111','cccccccc-cccc-4ccc-8ccc-ccccccccccc1') THEN RAISE EXCEPTION 'separate context flag bypass';END IF;END $f$;
UPDATE ravdic_shared_route_private.control SET chat_memory_context_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';rq uuid:='cccccccc-cccc-4ccc-8ccc-cccccccccc31';m uuid:='cccccccc-cccc-4ccc-8ccc-cccccccccc32';r jsonb;BEGIN
 r:=public.ai_shared_turn_prepare_v2(a,c,rq,m,1203,'chatgpt','Напомни NEBULA','medium');IF r->>'state'<>'prepared' THEN RAISE EXCEPTION 'prepare %',r;END IF;
 IF public.ai_chat_memory_change_v1(a,c,gen_random_uuid(),1204,'upsert',true,'cccccccc-cccc-4ccc-8ccc-cccccccccc22','summary','new pending edit',true)->>'state'<>'turn_pending' THEN RAISE EXCEPTION 'pending mutation accepted';END IF;
END $f$;
RESET ROLE;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';rq uuid:='cccccccc-cccc-4ccc-8ccc-cccccccccc31';r jsonb;BEGIN
 r:=public.ai_shared_turn_claim_v2(a,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2',c,rq);
 IF r->>'state'<>'admitted' THEN RAISE EXCEPTION 'deterministic claim failed %',r->>'state';END IF;
 IF jsonb_array_length(r->'messages')>40 OR r->'messages'->-1->>'content'<>'Напомни NEBULA' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'messages') m WHERE m->>'content'='Сохранённый код маяка NEBULA: зелёный маркер 742.') OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'messages') m WHERE m->>'content' LIKE '%Явная пользовательская память: NEBULA%') OR r::text LIKE '%чужой секрет%' THEN RAISE EXCEPTION 'long context/owner mismatch';END IF;
 r:=public.ai_shared_turn_settle_v2(a,c,rq,(r->>'claim')::uuid,'not_dispatched');IF r->>'state'<>'cancelled' OR r->>'revision'<>'1205' THEN RAISE EXCEPTION 'synthetic cancellation %',r;END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';r jsonb;BEGIN
 r:=public.ai_chat_memory_change_v1(a,c,gen_random_uuid(),1205,'delete',true,'cccccccc-cccc-4ccc-8ccc-cccccccccc22');IF r->>'state'<>'saved' OR jsonb_array_length(public.ai_chat_memory_read_v1(a,c)->'notes')<>0 THEN RAISE EXCEPTION 'note delete not physical';END IF;
END $f$;
RESET ROLE;
-- Unproven old/branch-style message prevents augmentation even though current owner is valid.
UPDATE ravdic_shared_route_private.control SET mode='draining';
INSERT INTO public.ai_messages(id,chat_id,role,content,created_at,attachments,citations) VALUES
 ('cccccccc-cccc-4ccc-8ccc-cccccccccc41','cccccccc-cccc-4ccc-8ccc-ccccccccccc1','user','unbound branch-style record',now(),'[]','[]');
UPDATE ravdic_shared_route_private.control SET mode='pilot';
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='cccccccc-cccc-4ccc-8ccc-ccccccccccc1';r jsonb;BEGIN
 IF public.ai_chat_memory_read_v1(a,c)->>'linearProven'<>'false' THEN RAISE EXCEPTION 'unbound history accepted';END IF;
 r:=public.ai_shared_turn_prepare_v2(a,c,gen_random_uuid(),gen_random_uuid(),1206,'chatgpt','NEBULA again','medium');IF r->>'state'<>'unsupported_context' THEN RAISE EXCEPTION 'unproven branch memory dispatched %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM public.ai_messages WHERE content='NEBULA again') THEN RAISE EXCEPTION 'failed context partially saved';END IF;END $f$;
SELECT 'CHAT_LINEAR_MEMORY_PASS' result;
