\set ON_ERROR_STOP on
\ir native-project-file-research-v4-test.sql
-- Extend the disposable fixture with exact catalog-confirmed canonical memory relations.
ALTER TABLE public.multi_memory_messages ADD UNIQUE(id,branch_id,chat_id,user_id);
CREATE TABLE public.multi_memory_records(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),branch_id uuid NOT NULL,chat_id uuid NOT NULL,user_id uuid NOT NULL,participant_id text,visibility text NOT NULL CHECK(visibility IN('shared','private')),content text NOT NULL CHECK(length(content) BETWEEN 1 AND 12000),pinned boolean NOT NULL DEFAULT false,active boolean NOT NULL DEFAULT true,created_at timestamptz NOT NULL DEFAULT now(),CHECK(visibility='shared' OR participant_id IS NOT NULL),FOREIGN KEY(branch_id,chat_id,user_id) REFERENCES public.multi_memory_branches(id,chat_id,user_id) ON DELETE CASCADE,UNIQUE(id,branch_id,chat_id,user_id));
CREATE TABLE public.multi_memory_sources(memory_id uuid NOT NULL,message_id uuid NOT NULL,branch_id uuid NOT NULL,chat_id uuid NOT NULL,user_id uuid NOT NULL,PRIMARY KEY(memory_id,message_id),FOREIGN KEY(memory_id,branch_id,chat_id,user_id) REFERENCES public.multi_memory_records(id,branch_id,chat_id,user_id) ON DELETE CASCADE,FOREIGN KEY(message_id,branch_id,chat_id,user_id) REFERENCES public.multi_memory_messages(id,branch_id,chat_id,user_id) ON DELETE CASCADE);
ALTER TABLE public.multi_memory_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.multi_memory_sources ENABLE ROW LEVEL SECURITY;
\ir multi-participant-memory-fixture.sql
GRANT EXECUTE ON FUNCTION public.multi_041_memory_editor_read_v3(uuid,uuid,uuid),public.multi_041_memory_editor_change_v3(uuid,uuid,uuid,uuid,uuid,bigint,text,boolean,uuid,text,text,text,text,boolean,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.multi_041_memory_context_v3(uuid,uuid,text,uuid,uuid,uuid,uuid,text) TO service_role;
INSERT INTO public.multi_memory_chats(id,user_id,title) VALUES('99999999-9999-4999-8999-999999990001','11111111-1111-4111-8111-111111111111','Memory synthetic'),('99999999-9999-4999-8999-999999990009','22222222-2222-4222-8222-222222222222','Foreign synthetic');
INSERT INTO public.multi_memory_branches(id,chat_id,user_id) VALUES('99999999-9999-4999-8999-999999990002','99999999-9999-4999-8999-999999990001','11111111-1111-4111-8111-111111111111'),('99999999-9999-4999-8999-999999990003','99999999-9999-4999-8999-999999990001','11111111-1111-4111-8111-111111111111'),('99999999-9999-4999-8999-999999990008','99999999-9999-4999-8999-999999990009','22222222-2222-4222-8222-222222222222');
INSERT INTO public.multi_rounds(id,user_id,chat_id,branch_id,plan,status)
 SELECT ids.r,'11111111-1111-4111-8111-111111111111','99999999-9999-4999-8999-999999990001',ids.b,'{"participants":[{"modelId":"gpt-6-sol","name":"GPT"},{"modelId":"gemini-3-7-flash","name":"Gemini"}],"prompt":"prior","sharePreviousRounds":true,"discussionMode":"sequential"}','completed'
 FROM (VALUES('99999999-9999-4999-8999-999999990004'::uuid,'99999999-9999-4999-8999-999999990002'::uuid),('99999999-9999-4999-8999-999999990005'::uuid,'99999999-9999-4999-8999-999999990003'::uuid)) ids(r,b);
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',false),set_config('fixture.valid_session','yes',false);
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='99999999-9999-4999-8999-999999990001';b uuid:='99999999-9999-4999-8999-999999990002';BEGIN
 IF public.multi_041_memory_editor_read_v3(a,c,b)->>'state'<>'disabled' THEN RAISE EXCEPTION 'editor default on';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET multi_memory_editor_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='99999999-9999-4999-8999-999999990001';b uuid:='99999999-9999-4999-8999-999999990002';rr uuid:='99999999-9999-4999-8999-999999990004';n uuid:='99999999-9999-4999-8999-999999990011';rq uuid:=gen_random_uuid();r jsonb;BEGIN
 r:=public.multi_041_memory_editor_read_v3(a,c,b);IF r->>'revision'<>'0' OR r->>'contextReady'<>'false' OR jsonb_array_length(r->'participants')<>2 THEN RAISE EXCEPTION 'initial read %',r;END IF;
 IF public.multi_041_memory_editor_read_v3(a,'99999999-9999-4999-8999-999999990009','99999999-9999-4999-8999-999999990008')->>'state'<>'not_found' THEN RAISE EXCEPTION 'foreign editor';END IF;
 r:=public.multi_041_memory_editor_change_v3(a,c,b,rr,rq,0,'upsert',true,n,'private','gpt-6-sol','fact','GPTONLY NEBULA private note',true,false);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'save private %',r;END IF;
 IF public.multi_041_memory_editor_change_v3(a,c,b,rr,rq,0,'upsert',true,n,'private','gpt-6-sol','fact','GPTONLY NEBULA private note',true,false)->>'state'<>'replayed' THEN RAISE EXCEPTION 'editor replay';END IF;
 IF public.multi_041_memory_editor_change_v3(a,c,b,rr,gen_random_uuid(),1,'upsert',true,n,'private','gpt-6-sol','fact','GPTONLY NEBULA private note',true,true)->>'state'<>'context_unavailable' THEN RAISE EXCEPTION 'activate before context';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET multi_memory_context_ready=true;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='99999999-9999-4999-8999-999999990001';b uuid:='99999999-9999-4999-8999-999999990002';sib uuid:='99999999-9999-4999-8999-999999990003';rr uuid:='99999999-9999-4999-8999-999999990004';n uuid:='99999999-9999-4999-8999-999999990011';r jsonb;BEGIN
 r:=public.multi_041_memory_editor_change_v3(a,c,b,rr,gen_random_uuid(),1,'upsert',true,n,'private','gpt-6-sol','fact','GPTONLY NEBULA private note',true,true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'activate private %',r;END IF;
 r:=public.multi_041_memory_editor_change_v3(a,c,b,rr,gen_random_uuid(),2,'upsert',true,n,'shared',NULL,'fact','scope leak',true,true);IF r->>'state'<>'scope_conflict' THEN RAISE EXCEPTION 'scope changed %',r;END IF;
 r:=public.multi_041_memory_editor_change_v3(a,c,b,rr,gen_random_uuid(),2,'upsert',true,'99999999-9999-4999-8999-999999990012','private','gemini-3-7-flash','fact','GEMINIONLY NEBULA private note',true,true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'Gemini note %',r;END IF;
 r:=public.multi_041_memory_editor_change_v3(a,c,b,rr,gen_random_uuid(),3,'upsert',true,'99999999-9999-4999-8999-999999990013','shared',NULL,'summary','SHARED NEBULA note',true,true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'shared note %',r;END IF;
 r:=public.multi_041_memory_editor_change_v3(a,c,sib,'99999999-9999-4999-8999-999999990005',gen_random_uuid(),0,'upsert',true,'99999999-9999-4999-8999-999999990014','private','gpt-6-sol','fact','SIBLING NEBULA note',true,true);IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'sibling fixture %',r;END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM public.multi_memory_records WHERE chat_id='99999999-9999-4999-8999-999999990001' AND active) THEN RAISE EXCEPTION 'legacy search visibility';END IF;END $f$;
INSERT INTO public.multi_memory_records(id,branch_id,chat_id,user_id,participant_id,visibility,content,pinned,active) VALUES('99999999-9999-4999-8999-999999990015','99999999-9999-4999-8999-999999990008','99999999-9999-4999-8999-999999990009','22222222-2222-4222-8222-222222222222','gpt-6-sol','private','FOREIGN NEBULA note',true,true);
INSERT INTO public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,participant_id,content)
 SELECT '99999999-9999-4999-8999-999999990002','99999999-9999-4999-8999-999999990001','11111111-1111-4111-8111-111111111111',i,'user',NULL,CASE WHEN i=1 THEN 'Old NEBULA beacon code 742' ELSE 'Unrelated historical message '||i END FROM generate_series(1,1200) i;
INSERT INTO public.multi_rounds(id,user_id,chat_id,branch_id,plan,status,step_cursor,steps,attempt_id)
 VALUES('99999999-9999-4999-8999-999999990006','11111111-1111-4111-8111-111111111111','99999999-9999-4999-8999-999999990001','99999999-9999-4999-8999-999999990002','{"participants":[{"modelId":"gpt-6-sol","name":"GPT"},{"modelId":"gemini-3-7-flash","name":"Gemini"}],"prompt":"NEBULA GPTONLY GEMINIONLY SIBLING FOREIGN","sharePreviousRounds":true,"discussionMode":"sequential"}','claimed',0,'[{"status":"preparing"},{"status":"waiting"}]','99999999-9999-4999-8999-999999990016');
INSERT INTO public.multi_041_attempts(id,round_id,step_index,model_id,status)VALUES('99999999-9999-4999-8999-999999990016','99999999-9999-4999-8999-999999990006',0,'gpt-6-sol','preparing');
INSERT INTO public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,content,round_id)VALUES('99999999-9999-4999-8999-999999990002','99999999-9999-4999-8999-999999990001','11111111-1111-4111-8111-111111111111',1201,'user','NEBULA current prompt','99999999-9999-4999-8999-999999990006');
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='99999999-9999-4999-8999-999999990001';b uuid:='99999999-9999-4999-8999-999999990002';rr uuid:='99999999-9999-4999-8999-999999990006';at uuid:='99999999-9999-4999-8999-999999990016';r jsonb;BEGIN
 r:=public.multi_041_memory_context_v3(a,s,'aal2',c,b,rr,at,'gpt-6-sol');
 IF r->>'state'<>'ok' OR r::text NOT LIKE '%GPTONLY%' OR r::text NOT LIKE '%SHARED%' OR r::text NOT LIKE '%Old NEBULA beacon code 742%' OR r::text LIKE '%GEMINIONLY%' OR r::text LIKE '%SIBLING NEBULA note%' OR r::text LIKE '%FOREIGN NEBULA note%' OR r::text LIKE '%NEBULA current prompt%' THEN RAISE EXCEPTION 'participant memory isolation %',r;END IF;
 IF public.multi_041_memory_context_v3(a,s,'aal2',c,b,rr,at,'gemini-3-7-flash')->>'state'<>'not_found' THEN RAISE EXCEPTION 'wrong participant admitted';END IF;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='99999999-9999-4999-8999-999999990001';b uuid:='99999999-9999-4999-8999-999999990002';rr uuid:='99999999-9999-4999-8999-999999990006';r jsonb;BEGIN
 r:=public.multi_041_memory_editor_change_v3(a,c,b,rr,gen_random_uuid(),4,'delete',true,'99999999-9999-4999-8999-999999990011');IF r->>'state'<>'round_pending' THEN RAISE EXCEPTION 'active round edited %',r;END IF;
END $f$;
RESET ROLE;
UPDATE public.multi_rounds SET status='stopped' WHERE id='99999999-9999-4999-8999-999999990006';
SET ROLE authenticated;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='99999999-9999-4999-8999-999999990001';b uuid:='99999999-9999-4999-8999-999999990002';rr uuid:='99999999-9999-4999-8999-999999990006';r jsonb;BEGIN
 r:=public.multi_041_memory_editor_change_v3(a,c,b,rr,gen_random_uuid(),4,'delete',true,'99999999-9999-4999-8999-999999990011');IF r->>'state'<>'saved' THEN RAISE EXCEPTION 'delete %',r;END IF;
END $f$;
RESET ROLE;
UPDATE public.multi_rounds SET status='claimed' WHERE id='99999999-9999-4999-8999-999999990006';
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';BEGIN
 IF public.multi_041_memory_context_v3(a,s,'aal2','99999999-9999-4999-8999-999999990001','99999999-9999-4999-8999-999999990002','99999999-9999-4999-8999-999999990006','99999999-9999-4999-8999-999999990016','gpt-6-sol')->>'state'<>'context_conflict' THEN RAISE EXCEPTION 'stale resumed memory';END IF;
END $f$;
RESET ROLE;
DO $f$ BEGIN IF EXISTS(SELECT 1 FROM public.multi_memory_records WHERE id='99999999-9999-4999-8999-999999990011') OR EXISTS(SELECT 1 FROM ravdic_multi_memory_editor_private.record_meta WHERE memory_id='99999999-9999-4999-8999-999999990011') THEN RAISE EXCEPTION 'deleted note persisted';END IF;END $f$;
SELECT 'MULTI_PARTICIPANT_MEMORY_PASS' result;
