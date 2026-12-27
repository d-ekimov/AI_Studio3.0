-- Authoritative per-account mobile workspace; isolated from legacy web records and recovery snapshots.
CREATE TABLE public.ai_mobile_workspace_records (
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 kind text NOT NULL CHECK(kind IN ('projects','tasks')),
 revision bigint NOT NULL CHECK(revision>0),
 mutation_id uuid NOT NULL,
 payload jsonb NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(user_id,kind),
 CHECK(octet_length(payload::text)<=1000000)
);
ALTER TABLE public.ai_mobile_workspace_records ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ai_mobile_workspace_records FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ai_mobile_workspace_payload_valid_v1(p_kind text,p_payload jsonb)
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
 ELSE RETURN false; END IF;
 RETURN true;
EXCEPTION WHEN data_exception THEN RETURN false;
END;$$;
REVOKE ALL ON FUNCTION public.ai_mobile_workspace_payload_valid_v1(text,jsonb) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ai_mobile_workspace_read_v1(p_expected_user uuid,p_kind text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE item public.ai_mobile_workspace_records%ROWTYPE;
BEGIN
 IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('projects','tasks') THEN RETURN jsonb_build_object('status','invalid');END IF;
 SELECT * INTO item FROM public.ai_mobile_workspace_records WHERE user_id=p_expected_user AND kind=p_kind;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','missing','kind',p_kind,'revision',0);END IF;
 RETURN jsonb_build_object('status','ready','kind',p_kind,'revision',item.revision,'payload',item.payload,'mutation_id',item.mutation_id);
END;$$;
CREATE FUNCTION public.ai_mobile_workspace_write_v1(p_expected_user uuid,p_kind text,p_revision bigint,p_mutation uuid,p_payload jsonb)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE item public.ai_mobile_workspace_records%ROWTYPE; rev bigint;
BEGIN
 IF NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(p_expected_user),false) THEN RAISE EXCEPTION 'account mismatch' USING ERRCODE='42501';END IF;
 IF p_revision IS NULL OR p_revision<0 OR p_mutation IS NULL OR NOT public.ai_mobile_workspace_payload_valid_v1(p_kind,p_payload) THEN RETURN jsonb_build_object('status','invalid');END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_expected_user::text||':mobile-workspace:'||p_kind,0));
 SELECT * INTO item FROM public.ai_mobile_workspace_records WHERE user_id=p_expected_user AND kind=p_kind FOR UPDATE;
 IF FOUND THEN
  IF item.mutation_id=p_mutation THEN
   IF item.payload=p_payload THEN RETURN jsonb_build_object('status','saved','kind',p_kind,'revision',item.revision,'payload',item.payload,'mutation_id',item.mutation_id);END IF;
   RETURN jsonb_build_object('status','conflict','revision',item.revision);
  END IF;
  IF item.revision<>p_revision THEN RETURN jsonb_build_object('status','conflict','revision',item.revision);END IF;
  rev:=item.revision+1;
  UPDATE public.ai_mobile_workspace_records SET revision=rev,mutation_id=p_mutation,payload=p_payload,updated_at=clock_timestamp() WHERE user_id=p_expected_user AND kind=p_kind;
 ELSE
  IF p_revision<>0 THEN RETURN jsonb_build_object('status','conflict','revision',0);END IF;
  rev:=1; INSERT INTO public.ai_mobile_workspace_records(user_id,kind,revision,mutation_id,payload) VALUES(p_expected_user,p_kind,rev,p_mutation,p_payload);
 END IF;
 RETURN jsonb_build_object('status','saved','kind',p_kind,'revision',rev,'payload',p_payload,'mutation_id',p_mutation);
END;$$;
REVOKE ALL ON FUNCTION public.ai_mobile_workspace_read_v1(uuid,text),public.ai_mobile_workspace_write_v1(uuid,text,bigint,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ai_mobile_workspace_read_v1(uuid,text),public.ai_mobile_workspace_write_v1(uuid,text,bigint,uuid,jsonb) TO authenticated;
