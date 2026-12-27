-- Extend existing mobile workspace to reusable participant templates only.
-- No existing project/task payloads are modified. Private participant memory
-- is explicitly excluded from template shape.
ALTER TABLE public.ai_mobile_workspace_records DROP CONSTRAINT ai_mobile_workspace_records_kind_check;
ALTER TABLE public.ai_mobile_workspace_records ADD CONSTRAINT ai_mobile_workspace_records_kind_check CHECK (kind IN ('projects','tasks','templates'));
CREATE OR REPLACE FUNCTION public.ai_mobile_workspace_payload_valid_v1(p_kind text,p_payload jsonb)
 RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $$
DECLARE p jsonb;t jsonb;n integer; ids text[]:='{}'; done_indices integer[]:='{}'; idx integer;
BEGIN
 IF p_payload IS NULL OR octet_length(p_payload::text)>1000000 THEN RETURN false; END IF;
 IF p_kind='projects' THEN
  IF jsonb_typeof(p_payload)<>'array' OR jsonb_array_length(p_payload)>500 THEN RETURN false; END IF;
  FOR p IN SELECT * FROM jsonb_array_elements(p_payload) LOOP
   IF jsonb_typeof(p)<>'object' OR NOT(p ?& ARRAY['id','name','description','notes','instructions','archived','tasks'])
    OR (p-ARRAY['id','name','description','notes','instructions','archived','tasks'])<>'{}'::jsonb
    OR jsonb_typeof(p->'id') IS DISTINCT FROM 'string' OR length(p->>'id') NOT BETWEEN 1 AND 128 OR p->>'id'=ANY(ids)
    OR jsonb_typeof(p->'name') IS DISTINCT FROM 'string' OR length(trim(p->>'name')) NOT BETWEEN 1 AND 200
    OR jsonb_typeof(p->'description') IS DISTINCT FROM 'string' OR length(p->>'description')>8000
    OR jsonb_typeof(p->'notes') IS DISTINCT FROM 'string' OR length(p->>'notes')>8000
    OR jsonb_typeof(p->'instructions') IS DISTINCT FROM 'string' OR length(p->>'instructions')>8000
    OR jsonb_typeof(p->'archived') IS DISTINCT FROM 'boolean'
    OR jsonb_typeof(p->'tasks') IS DISTINCT FROM 'array' OR jsonb_array_length(p->'tasks')>10000 THEN RETURN false; END IF;
   ids:=array_append(ids,p->>'id');
   FOR t IN SELECT * FROM jsonb_array_elements(p->'tasks') LOOP
    IF jsonb_typeof(t)<>'object' OR NOT(t ?& ARRAY['name','done','priority','deadline']) OR (t-ARRAY['name','done','priority','deadline'])<>'{}'::jsonb
     OR jsonb_typeof(t->'name') IS DISTINCT FROM 'string' OR length(trim(t->>'name')) NOT BETWEEN 1 AND 200
     OR jsonb_typeof(t->'done') IS DISTINCT FROM 'boolean' OR jsonb_typeof(t->'priority') IS DISTINCT FROM 'number' OR t->>'priority' NOT IN ('0','1','2','3')
     OR (t->'deadline'<>'null'::jsonb AND (jsonb_typeof(t->'deadline') IS DISTINCT FROM 'string' OR t->>'deadline' !~ '^\d{4}-\d{2}-\d{2}$')) THEN RETURN false; END IF;
   END LOOP;
  END LOOP;
 ELSIF p_kind='tasks' THEN
  IF jsonb_typeof(p_payload)<>'object' OR NOT(p_payload ?& ARRAY['names','done']) OR (p_payload-ARRAY['names','done'])<>'{}'::jsonb
   OR jsonb_typeof(p_payload->'names') IS DISTINCT FROM 'array' OR jsonb_typeof(p_payload->'done') IS DISTINCT FROM 'array' THEN RETURN false;END IF;
  n:=jsonb_array_length(p_payload->'names');
  IF n>10000 OR jsonb_array_length(p_payload->'done')>n OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_payload->'names') x WHERE jsonb_typeof(x)<>'string' OR length(trim(x#>>'{}')) NOT BETWEEN 1 AND 200) THEN RETURN false;END IF;
  FOR t IN SELECT * FROM jsonb_array_elements(p_payload->'done') LOOP
   IF jsonb_typeof(t)<>'number' OR t#>>'{}' !~ '^(0|[1-9][0-9]{0,4})$' THEN RETURN false;END IF;
   idx:=(t#>>'{}')::integer;
   IF idx>=n OR idx=ANY(done_indices) THEN RETURN false;END IF;
   done_indices:=array_append(done_indices,idx);
  END LOOP;
 ELSIF p_kind='templates' THEN
  IF jsonb_typeof(p_payload)<>'array' OR jsonb_array_length(p_payload)>50 THEN RETURN false;END IF;
  FOR p IN SELECT * FROM jsonb_array_elements(p_payload) LOOP
   IF jsonb_typeof(p)<>'object' OR NOT(p ?& ARRAY['modelId','name','role','tone','instructions','length','avatar'])
    OR (p-ARRAY['modelId','name','role','tone','instructions','length','avatar'])<>'{}'::jsonb
    OR jsonb_typeof(p->'modelId') IS DISTINCT FROM 'string' OR p->>'modelId' !~ '^[a-z0-9][a-z0-9-]{0,80}
    OR jsonb_typeof(p->'name') IS DISTINCT FROM 'string' OR length(trim(p->>'name')) NOT BETWEEN 1 AND 80
    OR jsonb_typeof(p->'role') IS DISTINCT FROM 'string' OR length(p->>'role')>120
    OR jsonb_typeof(p->'tone') IS DISTINCT FROM 'string' OR length(p->>'tone')>120
    OR jsonb_typeof(p->'instructions') IS DISTINCT FROM 'string' OR length(p->>'instructions')>12000
    OR jsonb_typeof(p->'length') IS DISTINCT FROM 'string' OR jsonb_typeof(p->'avatar') IS DISTINCT FROM 'string' OR p->>'length' NOT IN ('short','medium','long') OR p->>'avatar' NOT IN ('model','person','star','robot') THEN RETURN false;END IF;
   IF ((p->>'modelId')||':'||(p->>'name'))=ANY(ids) THEN RETURN false;END IF;
   ids:=array_append(ids,(p->>'modelId')||':'||(p->>'name'));
  END LOOP;
 ELSE RETURN false; END IF;
 RETURN true;
EXCEPTION WHEN data_exception THEN RETURN false;
END;$$;

CREATE OR REPLACE FUNCTION public.ai_mobile_workspace_read_v1(p_expected_user uuid,p_kind text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE item public.ai_mobile_workspace_records%ROWTYPE;
BEGIN
 IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('projects','tasks','templates') THEN RETURN jsonb_build_object('status','invalid');END IF;
 SELECT * INTO item FROM public.ai_mobile_workspace_records WHERE user_id=p_expected_user AND kind=p_kind;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','missing','kind',p_kind,'revision',0);END IF;
 RETURN jsonb_build_object('status','ready','kind',p_kind,'revision',item.revision,'payload',item.payload,'mutation_id',item.mutation_id);
END;$$;


    OR jsonb_typeof(p->'name') IS DISTINCT FROM 'string' OR length(trim(p->>'name')) NOT BETWEEN 1 AND 80
    OR jsonb_typeof(p->'role') IS DISTINCT FROM 'string' OR length(p->>'role')>120
    OR jsonb_typeof(p->'tone') IS DISTINCT FROM 'string' OR length(p->>'tone')>120
    OR jsonb_typeof(p->'instructions') IS DISTINCT FROM 'string' OR length(p->>'instructions')>12000
    OR jsonb_typeof(p->'length') IS DISTINCT FROM 'string' OR jsonb_typeof(p->'avatar') IS DISTINCT FROM 'string' OR p->>'length' NOT IN ('short','medium','long') OR p->>'avatar' NOT IN ('model','person','star','robot') THEN RETURN false;END IF;
   IF ((p->>'modelId')||':'||(p->>'name'))=ANY(ids) THEN RETURN false;END IF;
   ids:=array_append(ids,(p->>'modelId')||':'||(p->>'name'));
  END LOOP;
 ELSE RETURN false; END IF;
 RETURN true;
EXCEPTION WHEN data_exception THEN RETURN false;
END;$$;

CREATE OR REPLACE FUNCTION public.ai_mobile_workspace_read_v1(p_expected_user uuid,p_kind text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE item public.ai_mobile_workspace_records%ROWTYPE;
BEGIN
 IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('projects','tasks','templates') THEN RETURN jsonb_build_object('status','invalid');END IF;
 SELECT * INTO item FROM public.ai_mobile_workspace_records WHERE user_id=p_expected_user AND kind=p_kind;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','missing','kind',p_kind,'revision',0);END IF;
 RETURN jsonb_build_object('status','ready','kind',p_kind,'revision',item.revision,'payload',item.payload,'mutation_id',item.mutation_id);
END;$$;

