-- Only synthetic test database. Never run against production.
DO $$
DECLARE a uuid:='00000000-0000-4000-8000-000000000001'; b uuid:='00000000-0000-4000-8000-000000000002';
BEGIN
 IF has_table_privilege('authenticated','public.media_generation_tasks','select') OR has_table_privilege('anon','public.media_generation_tasks','select') OR has_function_privilege('authenticated','public.media_task_claim(uuid,text,text,text,text,text,text)','execute') THEN RAISE EXCEPTION 'direct access'; END IF;
 IF NOT (SELECT claimed FROM public.media_task_claim(a,repeat('a',32),'image','recraft-v4-1','flash','fixture',repeat('x',43))) THEN RAISE EXCEPTION 'claim missing'; END IF;
 IF (SELECT claimed FROM public.media_task_claim(a,repeat('a',32),'image','recraft-v4-1','flash','fixture',repeat('x',43))) THEN RAISE EXCEPTION 'duplicate'; END IF;
 IF (SELECT claimed FROM public.media_task_claim(a,repeat('b',32),'image','recraft-v4-1','flash','fixture',repeat('x',43))) THEN RAISE EXCEPTION 'ambiguous dispatch unlocked'; END IF;
 IF NOT (SELECT claimed FROM public.media_task_claim(b,repeat('a',32),'image','recraft-v4-1','flash','fixture',repeat('x',43))) THEN RAISE EXCEPTION 'account isolation'; END IF;
 IF public.media_task_archive(a,repeat('a',32),true) THEN RAISE EXCEPTION 'archived in flight'; END IF;
 IF public.media_task_archive(b,repeat('b',32),true) THEN RAISE EXCEPTION 'unexpected archive'; END IF;
 UPDATE public.media_generation_tasks SET status='success',request_id='1' WHERE user_id=a;
 IF NOT public.media_task_archive(a,repeat('a',32),false) THEN RAISE EXCEPTION 'archive failed'; END IF;
 IF (SELECT claimed FROM public.media_task_claim(a,repeat('a',32),'image','recraft-v4-1','flash','fixture',repeat('x',43))) THEN RAISE EXCEPTION 'archived ID reused'; END IF;
 IF NOT (SELECT claimed FROM public.media_task_claim(a,repeat('b',32),'image','recraft-v4-1','flash','fixture',repeat('x',43))) THEN RAISE EXCEPTION 'new request blocked'; END IF;
END $$;
