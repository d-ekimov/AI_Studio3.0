\set ON_ERROR_STOP on
\ir shared-native-multi-grounded-receipts-test.sql
\ir shared-native-multi-research-history-candidate.sql
\i /tmp/ravdic-native-research-snapshot-create.sql
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab051';j uuid:=current_setting('fixture.native_research_job')::uuid;cap jsonb;before_seq bigint;newid uuid;
BEGIN
 cap:=public.multi_041_research_capabilities_v3(a,s,'aal2');
 IF cap->>'researchHistoryVersion'<>'1' OR cap->>'nativeResearch'<>'false' OR jsonb_array_length(cap->'researchModels')<>3 THEN RAISE EXCEPTION 'capability does not separate history from new paid work %',cap;END IF;
 IF NOT public.multi_041_research_history_required_v3(a,c,b) THEN RAISE EXCEPTION 'research history requirement not detected';END IF;
 BEGIN PERFORM public.multi_041_restore(a,c,b,NULL,20);RAISE EXCEPTION 'legacy stripped research';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_restore_rich_v2(a,c,b,NULL,20);RAISE EXCEPTION 'attachment-only client stripped research';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.multi_041_restore_research_v3(a,gen_random_uuid(),'aal2',c,b,NULL,20);RAISE EXCEPTION 'wrong session restore';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF EXISTS(SELECT 1 FROM public.multi_041_restore_research_v3(a,s,'aal2','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',b,NULL,20)) THEN RAISE EXCEPTION 'foreign research restored';END IF;
 IF (SELECT count(*) FROM public.multi_041_restore_research_v3(a,s,'aal2',c,b,NULL,2) WHERE role='assistant' AND research_job_id=j AND citations->0->>'label'='S1' AND citations->0->>'quote'='synthetic source')<>2 THEN RAISE EXCEPTION 'assistant citation restore lost';END IF;
 SELECT min(sequence_no) INTO before_seq FROM public.multi_041_restore_research_v3(a,s,'aal2',c,b,NULL,2);
 IF (SELECT count(*) FROM public.multi_041_restore_research_v3(a,s,'aal2',c,b,before_seq,2) WHERE role='user' AND research_job_id=j AND citations='[]' AND content='research question')<>1 THEN RAISE EXCEPTION 'older research user message lost';END IF;
 -- Actual next native round stores historical context, preserving citations with source identity.
 newid:=public.multi_041_create(a,c,b,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab090',(current_setting('fixture.native_research_plan')::jsonb)||jsonb_build_object('prompt','next independent question'));
 IF newid<>'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab090'::uuid THEN RAISE EXCEPTION 'next round not created';END IF;
END $f$;
RESET ROLE;
DO $f$ DECLARE p jsonb;j text:=current_setting('fixture.native_research_job');BEGIN
 SELECT previous INTO STRICT p FROM public.multi_rounds WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab090';
 IF (SELECT count(*) FROM jsonb_array_elements(p) x WHERE x->>'research_job_id'=j AND x->'citations'->0->>'label'='S1')<>2 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p) x WHERE x->>'research_job_id'=j AND x->>'role'='user') THEN RAISE EXCEPTION 'historical source snapshot incomplete %',p;END IF;
 BEGIN UPDATE public.multi_rounds SET previous='[]' WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab090';RAISE EXCEPTION 'history snapshot editable';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN PERFORM public.multi_041_restore_research_v3('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab050','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaab051',NULL,20);RAISE EXCEPTION 'direct client v3 service access';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN RAISE NOTICE 'SHARED_NATIVE_RESEARCH_HISTORY_PASS exact user/assistant source identity, pagination, wrong session/foreign denied, immutable historical snapshot, restore while paid flags disabled';END $f$;
