-- Additive, independently disabled stable task mutation phase. Do not deploy before separate approval.
-- Requires the exact closed phase-one identity enrollment module, not a legacy fixture or main merge.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='15s';
LOCK TABLE public.ai_mobile_workspace_records IN ACCESS SHARE MODE;
DO $guard$ DECLARE actual text; t text; r text; BEGIN
 SELECT result.fingerprint INTO actual FROM (
WITH rels AS (
 SELECT c.oid,n.nspname,c.relname,c.relrowsecurity,c.relforcerowsecurity
 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
 WHERE (n.nspname='public' AND c.relname='ai_mobile_workspace_records') OR (n.nspname='auth' AND c.relname IN('users','sessions','mfa_factors'))
), cols AS (
 SELECT r.nspname,r.relname,a.attnum,a.attname,pg_catalog.format_type(a.atttypid,a.atttypmod) AS data_type,a.attnotnull
 FROM rels r JOIN pg_catalog.pg_attribute a ON a.attrelid=r.oid WHERE a.attnum>0 AND NOT a.attisdropped
), policies AS (
 SELECT r.nspname,r.relname,p.polname,p.polpermissive,p.polcmd,array(SELECT CASE WHEN q=0 THEN 'public' ELSE pg_catalog.pg_get_userbyid(q)::text END FROM unnest(p.polroles) q ORDER BY 1) AS roles,pg_catalog.pg_get_expr(p.polqual,p.polrelid) AS using_expr,pg_catalog.pg_get_expr(p.polwithcheck,p.polrelid) AS check_expr FROM rels r JOIN pg_catalog.pg_policy p ON p.polrelid=r.oid
), grants AS (
 SELECT nspname,relname,relrowsecurity,relforcerowsecurity,has_table_privilege('authenticated',oid,'SELECT,INSERT,UPDATE,DELETE') AS auth_direct,has_table_privilege('anon',oid,'SELECT,INSERT,UPDATE,DELETE') AS anon_direct FROM rels
), constraints AS (
 SELECT r.nspname,r.relname,c.conname,c.contype,pg_catalog.pg_get_constraintdef(c.oid) AS def FROM rels r JOIN pg_catalog.pg_constraint c ON c.conrelid=r.oid
), fn AS (
 SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args,pg_get_functiondef(p.oid) def,has_function_privilege('authenticated',p.oid,'EXECUTE') auth_execute,has_function_privilege('anon',p.oid,'EXECUTE') anon_execute FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
 WHERE (n.nspname='auth' AND p.proname IN('uid','jwt')) OR (n.nspname='public' AND p.proname IN('ai_mobile_chat_cloud_authorized_v1','ai_mobile_workspace_read_v1','ai_mobile_workspace_write_v1','ai_mobile_workspace_payload_valid_v1')) OR (n.nspname='ravdic_mobile_session_gate_private' AND p.proname IN('applies','current_account'))
), snapshot AS (
 SELECT jsonb_build_object('columns',(SELECT jsonb_agg(to_jsonb(cols) ORDER BY nspname,relname,attnum) FROM cols),'policies',(SELECT jsonb_agg(to_jsonb(policies) ORDER BY nspname,relname,polname) FROM policies),'grants',(SELECT jsonb_agg(to_jsonb(grants) ORDER BY nspname,relname) FROM grants),'constraints',(SELECT jsonb_agg(to_jsonb(constraints) ORDER BY nspname,relname,conname) FROM constraints),'functions',(SELECT jsonb_agg(to_jsonb(fn) ORDER BY nspname,proname,args) FROM fn)) AS data
)
SELECT encode(sha256(convert_to(data::text,'UTF8')),'hex') AS fingerprint,(SELECT count(*) FROM rels) AS relations,(SELECT count(*) FROM cols) AS columns,(SELECT count(*) FROM fn) AS functions FROM snapshot
 ) result;
 IF actual IS DISTINCT FROM '11fe966708166803ed71c33745e6bab325d1eb67ee2a3230a1c9ed35337bec77' OR to_regnamespace('ravdic_workspace_identity_private') IS NULL OR to_regprocedure('public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb)') IS NOT NULL OR to_regclass('ravdic_workspace_identity_private.mutation_control') IS NOT NULL OR to_regclass('ravdic_workspace_identity_private.mutation_pilot_accounts') IS NOT NULL OR to_regclass('ravdic_workspace_identity_private.mutation_receipts') IS NOT NULL OR to_regclass('ravdic_workspace_identity_private.tombstones') IS NOT NULL THEN RAISE EXCEPTION 'Workspace mutation dependency drift; stop before schema changes';END IF;
 IF (SELECT p.prosrc FROM pg_proc p WHERE oid=to_regprocedure('ravdic_workspace_identity_private.assert_owner(uuid)')) IS DISTINCT FROM $expected_0$
DECLARE a uuid:=auth.uid(); jwt jsonb:=auth.jwt(); sid text; sess auth.sessions%ROWTYPE;
BEGIN
 IF a IS NULL OR a IS DISTINCT FROM p_expected OR NOT EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.control WHERE singleton AND mode='pilot')
 OR NOT EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.pilot_accounts WHERE user_id=a AND enabled AND allowed_until>clock_timestamp()) THEN
 RAISE EXCEPTION 'Closed workspace identity preview unavailable' USING ERRCODE='42501'; END IF;
 sid:=jwt->>'session_id';
 IF jwt->>'role' IS DISTINCT FROM 'authenticated' OR jwt->>'client_id' IS NOT NULL OR sid IS NULL OR sid !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO sess FROM auth.sessions WHERE id=sid::uuid AND user_id=a AND oauth_client_id IS NULL AND (not_after IS NULL OR not_after>clock_timestamp());
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=a AND u.deleted_at IS NULL AND NOT u.is_anonymous AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) AND (u.email_confirmed_at IS NOT NULL OR u.phone_confirmed_at IS NOT NULL))
 OR (EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=a AND f.status::text='verified') AND ((jwt->>'aal') IS DISTINCT FROM 'aal2' OR sess.aal::text IS DISTINCT FROM 'aal2'))
 OR NOT coalesce(public.ai_mobile_chat_cloud_authorized_v1(a),false) THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 RETURN a;
END $expected_0$ THEN RAISE EXCEPTION 'Phase-one identity function drift'; END IF;
 IF (SELECT p.prosrc FROM pg_proc p WHERE oid=to_regprocedure('ravdic_workspace_identity_private.get_or_enroll(uuid,text,boolean,bigint,uuid)')) IS DISTINCT FROM $expected_1$
DECLARE a uuid; item public.ai_mobile_workspace_records%ROWTYPE; h ravdic_workspace_identity_private.heads%ROWTYPE; has_head boolean; has_source boolean; sig bytea; n integer; rows jsonb;
BEGIN
 a:=ravdic_workspace_identity_private.assert_owner(p_expected);
 IF p_kind IS NULL OR p_kind NOT IN('tasks','projects') OR p_enroll IS NULL OR (p_enroll AND (p_revision IS NULL OR p_revision<1 OR p_mutation IS NULL)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(a::text||':mobile-workspace:'||p_kind,0));
 a:=ravdic_workspace_identity_private.assert_owner(p_expected);
 SELECT * INTO h FROM ravdic_workspace_identity_private.heads WHERE user_id=a AND kind=p_kind;
 has_head:=FOUND;
 SELECT * INTO item FROM public.ai_mobile_workspace_records WHERE user_id=a AND kind=p_kind;
 has_source:=FOUND;
 IF NOT has_source THEN RETURN jsonb_build_object('status',CASE WHEN has_head THEN 'legacy_conflict' ELSE 'missing' END,'kind',p_kind,'revision',0); END IF;
 IF NOT public.ai_mobile_workspace_payload_valid_v1(p_kind,item.payload) THEN RETURN jsonb_build_object('status','unsupported','kind',p_kind,'revision',item.revision); END IF;
 sig:=sha256(convert_to(item.payload::text,'UTF8'));
 IF has_head AND (h.revision IS DISTINCT FROM item.revision OR h.mutation_id IS DISTINCT FROM item.mutation_id OR h.payload_sha256 IS DISTINCT FROM sig) THEN
 RETURN jsonb_build_object('status','legacy_conflict','kind',p_kind,'revision',item.revision); END IF;
 IF p_enroll AND (p_revision IS DISTINCT FROM item.revision OR p_mutation IS DISTINCT FROM item.mutation_id) THEN RETURN jsonb_build_object('status','conflict','kind',p_kind,'revision',item.revision); END IF;
 IF NOT has_head AND NOT p_enroll THEN RETURN jsonb_build_object('status','not_enrolled','kind',p_kind,'revision',item.revision,'mutation_id',item.mutation_id); END IF;
 IF p_kind='tasks' THEN n:=jsonb_array_length(item.payload->'names');
 ELSE SELECT coalesce(sum(jsonb_array_length(p->'tasks')),0)::integer INTO n FROM jsonb_array_elements(item.payload) p; END IF;
 IF n>10000 THEN RETURN jsonb_build_object('status','unsupported','kind',p_kind,'revision',item.revision); END IF;
 IF NOT has_head THEN
  -- Last permission check before the first insert. Enrollment never updates the v1 workspace.
  a:=ravdic_workspace_identity_private.assert_owner(p_expected);
  INSERT INTO ravdic_workspace_identity_private.heads(user_id,kind,revision,mutation_id,payload_sha256,active_tasks) VALUES(a,p_kind,item.revision,item.mutation_id,sig,n);
  IF p_kind='tasks' THEN
   INSERT INTO ravdic_workspace_identity_private.identities(user_id,kind,project_local_id,slot)
   SELECT a,p_kind,'',(ord-1)::integer FROM jsonb_array_elements(item.payload->'names') WITH ORDINALITY AS e(v,ord);
  ELSE
   INSERT INTO ravdic_workspace_identity_private.identities(user_id,kind,project_local_id,slot)
   SELECT a,p_kind,p->>'id',(tord-1)::integer FROM jsonb_array_elements(item.payload) p CROSS JOIN LATERAL jsonb_array_elements(p->'tasks') WITH ORDINALITY AS t(v,tord);
  END IF;
 ELSE
  IF h.active_tasks<>n THEN RAISE EXCEPTION 'Identity metadata invariant' USING ERRCODE='55000'; END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('project_id',NULLIF(i.project_local_id,''),'slot',i.slot,'task_id',i.stable_id) ORDER BY i.project_local_id COLLATE "C",i.slot),'[]'::jsonb) INTO rows FROM ravdic_workspace_identity_private.identities i WHERE i.user_id=a AND i.kind=p_kind;
 IF jsonb_array_length(rows)<>n THEN RAISE EXCEPTION 'Identity metadata invariant' USING ERRCODE='55000'; END IF;
 a:=ravdic_workspace_identity_private.assert_owner(p_expected);
 RETURN jsonb_build_object('status','ready','kind',p_kind,'revision',item.revision,'mutation_id',item.mutation_id,'identities',rows);
END $expected_1$ THEN RAISE EXCEPTION 'Phase-one identity function drift'; END IF;
 IF (SELECT p.prosrc FROM pg_proc p WHERE oid=to_regprocedure('ravdic_workspace_identity_private.read_current(uuid,text)')) IS DISTINCT FROM $expected_2$
 SELECT ravdic_workspace_identity_private.get_or_enroll(p_expected,p_kind,false,NULL,NULL);
$expected_2$ THEN RAISE EXCEPTION 'Phase-one identity function drift'; END IF;
 IF (SELECT p.prosrc FROM pg_proc p WHERE oid=to_regprocedure('ravdic_workspace_identity_private.enroll_current(uuid,text,bigint,uuid)')) IS DISTINCT FROM $expected_3$
 SELECT ravdic_workspace_identity_private.get_or_enroll(p_expected,p_kind,true,p_revision,p_mutation);
$expected_3$ THEN RAISE EXCEPTION 'Phase-one identity function drift'; END IF;
 IF (SELECT p.prosrc FROM pg_proc p WHERE oid=to_regprocedure('public.ai_mobile_workspace_identity_read_v2(uuid,text)')) IS DISTINCT FROM $expected_4$
 SELECT ravdic_workspace_identity_private.read_current(p_expected_user,p_kind);
$expected_4$ THEN RAISE EXCEPTION 'Phase-one identity function drift'; END IF;
 IF (SELECT p.prosrc FROM pg_proc p WHERE oid=to_regprocedure('public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid)')) IS DISTINCT FROM $expected_5$
 SELECT ravdic_workspace_identity_private.enroll_current(p_expected_user,p_kind,p_revision,p_mutation);
$expected_5$ THEN RAISE EXCEPTION 'Phase-one identity function drift'; END IF;
 IF (SELECT count(*) FROM ravdic_workspace_identity_private.control WHERE singleton AND mode='disabled')<>1
 OR EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.pilot_accounts WHERE enabled AND allowed_until>clock_timestamp())
 OR (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='ravdic_workspace_identity_private' AND c.relkind='r' AND c.relrowsecurity)<>4
 OR (SELECT array_agg(attname::text||':'||format_type(atttypid,atttypmod)||':'||attnotnull::text ORDER BY attnum) FROM pg_attribute WHERE attrelid='ravdic_workspace_identity_private.heads'::regclass AND attnum>0 AND NOT attisdropped) IS DISTINCT FROM ARRAY['user_id:uuid:true','kind:text:true','revision:bigint:true','mutation_id:uuid:true','payload_sha256:bytea:true','active_tasks:integer:true']
 OR (SELECT array_agg(attname::text||':'||format_type(atttypid,atttypmod)||':'||attnotnull::text ORDER BY attnum) FROM pg_attribute WHERE attrelid='ravdic_workspace_identity_private.identities'::regclass AND attnum>0 AND NOT attisdropped) IS DISTINCT FROM ARRAY['user_id:uuid:true','kind:text:true','project_local_id:text:true','slot:integer:true','stable_id:uuid:true']
 OR (SELECT count(*) FROM pg_constraint WHERE conrelid='ravdic_workspace_identity_private.identities'::regclass AND contype IN('p','u','f'))<>3
 OR (SELECT count(*) FROM pg_constraint WHERE conrelid='ravdic_workspace_identity_private.heads'::regclass AND contype IN('p','f'))<>2
 THEN RAISE EXCEPTION 'Phase-one must be closed and have exact identity shape'; END IF;
 FOR r IN SELECT unnest(ARRAY['anon','authenticated','service_role']) LOOP
  FOR t IN SELECT unnest(ARRAY['control','pilot_accounts','heads','identities']) LOOP
   IF has_table_privilege(r,'ravdic_workspace_identity_private.'||t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'Phase-one direct access drift'; END IF;
  END LOOP;
 END LOOP;
 IF NOT has_function_privilege('authenticated','public.ai_mobile_workspace_identity_read_v2(uuid,text)','EXECUTE') OR NOT has_function_privilege('authenticated','public.ai_mobile_workspace_identity_enroll_v2(uuid,text,bigint,uuid)','EXECUTE') THEN RAISE EXCEPTION 'Phase-one wrapper ACL drift';END IF;
END $guard$;

CREATE TABLE ravdic_workspace_identity_private.mutation_control(singleton boolean PRIMARY KEY CHECK(singleton),mode text NOT NULL CHECK(mode IN('disabled','pilot')));
INSERT INTO ravdic_workspace_identity_private.mutation_control VALUES(true,'disabled');
CREATE TABLE ravdic_workspace_identity_private.mutation_pilot_accounts(user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,enabled boolean NOT NULL DEFAULT false,allowed_until timestamptz NOT NULL);
CREATE TABLE ravdic_workspace_identity_private.mutation_receipts(
 user_id uuid NOT NULL,kind text NOT NULL,mutation_id uuid NOT NULL,operation_sha256 bytea NOT NULL CHECK(octet_length(operation_sha256)=32),
 applied_revision bigint NOT NULL CHECK(applied_revision>1),task_id uuid NOT NULL,
 PRIMARY KEY(user_id,kind,mutation_id),UNIQUE(user_id,kind,applied_revision),
 FOREIGN KEY(user_id,kind) REFERENCES ravdic_workspace_identity_private.heads(user_id,kind) ON DELETE CASCADE
);
CREATE TABLE ravdic_workspace_identity_private.tombstones(
 user_id uuid NOT NULL,kind text NOT NULL,stable_id uuid NOT NULL,deleted_revision bigint NOT NULL CHECK(deleted_revision>1),
 PRIMARY KEY(user_id,kind,stable_id),
 FOREIGN KEY(user_id,kind) REFERENCES ravdic_workspace_identity_private.heads(user_id,kind) ON DELETE CASCADE
);
ALTER TABLE ravdic_workspace_identity_private.mutation_control ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_workspace_identity_private.mutation_pilot_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_workspace_identity_private.mutation_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ravdic_workspace_identity_private.tombstones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ravdic_workspace_identity_private.mutation_control,ravdic_workspace_identity_private.mutation_pilot_accounts,ravdic_workspace_identity_private.mutation_receipts,ravdic_workspace_identity_private.tombstones FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ravdic_workspace_identity_private.assert_mutator(p_expected uuid) RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE a uuid;
BEGIN
 a:=ravdic_workspace_identity_private.assert_owner(p_expected);
 IF NOT EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.mutation_control WHERE singleton AND mode='pilot')
 OR NOT EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.mutation_pilot_accounts WHERE user_id=a AND enabled AND allowed_until>clock_timestamp()) THEN RAISE EXCEPTION 'Closed workspace mutation unavailable' USING ERRCODE='42501'; END IF;
 RETURN a;
END $f$;

CREATE FUNCTION ravdic_workspace_identity_private.task_value_valid(p_kind text,p_value jsonb) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path='' AS $f$
BEGIN
 IF jsonb_typeof(p_value) IS DISTINCT FROM 'object' OR jsonb_typeof(p_value->'name') IS DISTINCT FROM 'string' OR length(trim(p_value->>'name')) NOT BETWEEN 1 AND 200 OR jsonb_typeof(p_value->'done') IS DISTINCT FROM 'boolean' THEN RETURN false; END IF;
 IF p_kind='tasks' THEN RETURN p_value ?& ARRAY['name','done'] AND p_value-ARRAY['name','done']='{}'::jsonb; END IF;
 IF p_kind IS DISTINCT FROM 'projects' OR NOT(p_value ?& ARRAY['name','done','priority','deadline']) OR p_value-ARRAY['name','done','priority','deadline']<>'{}'::jsonb OR jsonb_typeof(p_value->'priority') IS DISTINCT FROM 'number' OR p_value->>'priority' NOT IN('0','1','2','3') THEN RETURN false; END IF;
 IF p_value->'deadline'='null'::jsonb THEN RETURN true; END IF;
 IF jsonb_typeof(p_value->'deadline') IS DISTINCT FROM 'string' OR p_value->>'deadline' !~ '^\d{4}-\d{2}-\d{2}$' THEN RETURN false; END IF;
 RETURN to_char((p_value->>'deadline')::date,'YYYY-MM-DD')=p_value->>'deadline';
EXCEPTION WHEN data_exception THEN RETURN false;
END $f$;

CREATE FUNCTION ravdic_workspace_identity_private.mutate_current(p_expected uuid,p_kind text,p_revision bigint,p_expected_mutation uuid,p_mutation uuid,p_op jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a uuid; w public.ai_mobile_workspace_records%ROWTYPE; h ravdic_workspace_identity_private.heads%ROWTYPE; receipt ravdic_workspace_identity_private.mutation_receipts%ROWTYPE; action text; tid uuid; before_id uuid; dest text;
 target jsonb; target_value jsonb; entries jsonb; next_entries jsonb; payload jsonb; written jsonb; op_sig bytea; src_sig bytea; next_sig bytea; n integer; old_n integer; insertion_key integer; affected integer; live_count integer; found_head boolean;
BEGIN
 a:=ravdic_workspace_identity_private.assert_mutator(p_expected);
 IF p_kind IS NULL OR p_kind NOT IN('tasks','projects') OR p_revision IS NULL OR p_revision NOT BETWEEN 1 AND 9007199254740990 OR p_expected_mutation IS NULL OR p_mutation IS NULL OR p_mutation=p_expected_mutation OR jsonb_typeof(p_op) IS DISTINCT FROM 'object' OR octet_length(p_op::text)>4096 OR NOT(p_op ?& ARRAY['action','id']) OR jsonb_typeof(p_op->'action') IS DISTINCT FROM 'string' OR jsonb_typeof(p_op->'id') IS DISTINCT FROM 'string' OR p_op->>'id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 action:=p_op->>'action';tid:=(p_op->>'id')::uuid;
 IF action IN('create','move') THEN
  IF NOT(p_op ?& ARRAY['action','id','projectId','beforeId']) OR (p_op->'beforeId' IS DISTINCT FROM 'null'::jsonb AND (jsonb_typeof(p_op->'beforeId') IS DISTINCT FROM 'string' OR p_op->>'beforeId' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) OR (p_kind='tasks' AND p_op->'projectId' IS DISTINCT FROM 'null'::jsonb) OR (p_kind='projects' AND (jsonb_typeof(p_op->'projectId') IS DISTINCT FROM 'string' OR length(p_op->>'projectId') NOT BETWEEN 1 AND 128)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  dest:=coalesce(p_op->>'projectId','');before_id:=(p_op->>'beforeId')::uuid;
  IF before_id=tid THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF action='create' THEN
   IF NOT(p_op ? 'value') OR p_op-ARRAY['action','id','projectId','beforeId','value']<>'{}'::jsonb OR NOT ravdic_workspace_identity_private.task_value_valid(p_kind,p_op->'value') THEN RETURN jsonb_build_object('status','invalid');END IF;
   target_value:=p_op->'value';
  ELSIF p_op-ARRAY['action','id','projectId','beforeId']<>'{}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSIF action='edit' THEN
  IF NOT(p_op ? 'value') OR p_op-ARRAY['action','id','value']<>'{}'::jsonb OR NOT ravdic_workspace_identity_private.task_value_valid(p_kind,p_op->'value') THEN RETURN jsonb_build_object('status','invalid');END IF;
  target_value:=p_op->'value';
 ELSIF action='set_done' THEN
  IF NOT(p_op ? 'done') OR p_op-ARRAY['action','id','done']<>'{}'::jsonb OR jsonb_typeof(p_op->'done') IS DISTINCT FROM 'boolean' THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSIF action='delete' THEN
  IF p_op-ARRAY['action','id']<>'{}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSE RETURN jsonb_build_object('status','invalid');END IF;
 op_sig:=sha256(convert_to(jsonb_build_object('expectedRevision',p_revision,'expectedMutation',p_expected_mutation,'operation',p_op)::text,'UTF8'));
 PERFORM pg_advisory_xact_lock(hashtextextended(a::text||':mobile-workspace:'||p_kind,0));
 a:=ravdic_workspace_identity_private.assert_mutator(p_expected);
 SELECT * INTO receipt FROM ravdic_workspace_identity_private.mutation_receipts WHERE user_id=a AND kind=p_kind AND mutation_id=p_mutation;
 IF FOUND THEN
  IF receipt.operation_sha256=op_sig THEN RETURN jsonb_build_object('status','replayed','kind',p_kind,'applied_revision',receipt.applied_revision,'mutation_id',p_mutation,'task_id',receipt.task_id);END IF;
  RETURN jsonb_build_object('status','mutation_conflict','kind',p_kind);
 END IF;
 SELECT * INTO h FROM ravdic_workspace_identity_private.heads WHERE user_id=a AND kind=p_kind FOR UPDATE;
 found_head:=FOUND;
 SELECT * INTO w FROM public.ai_mobile_workspace_records WHERE user_id=a AND kind=p_kind FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status',CASE WHEN found_head THEN 'legacy_conflict' ELSE 'missing' END,'kind',p_kind);END IF;
 IF NOT found_head THEN RETURN jsonb_build_object('status','not_enrolled','kind',p_kind,'revision',w.revision);END IF;
 src_sig:=sha256(convert_to(w.payload::text,'UTF8'));
 IF h.revision IS DISTINCT FROM w.revision OR h.mutation_id IS DISTINCT FROM w.mutation_id OR h.payload_sha256 IS DISTINCT FROM src_sig THEN RETURN jsonb_build_object('status','legacy_conflict','kind',p_kind,'revision',w.revision); END IF;
 IF p_revision IS DISTINCT FROM w.revision OR p_expected_mutation IS DISTINCT FROM w.mutation_id THEN RETURN jsonb_build_object('status','conflict','kind',p_kind,'revision',w.revision);END IF;
 IF NOT public.ai_mobile_workspace_payload_valid_v1(p_kind,w.payload) THEN RETURN jsonb_build_object('status','unsupported','kind',p_kind);END IF;
 IF p_kind='tasks' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.stable_id,'project','', 'slot',t.ord-1,'value',jsonb_build_object('name',t.v#>>'{}','done',(w.payload->'done') @> jsonb_build_array(t.ord-1))) ORDER BY t.ord),'[]'::jsonb) INTO entries
  FROM jsonb_array_elements(w.payload->'names') WITH ORDINALITY AS t(v,ord)
  LEFT JOIN ravdic_workspace_identity_private.identities i ON i.user_id=a AND i.kind=p_kind AND i.project_local_id='' AND i.slot=t.ord-1;
 ELSE
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.stable_id,'project',p.v->>'id','slot',t.ord-1,'value',t.v) ORDER BY p.ord,t.ord),'[]'::jsonb) INTO entries
  FROM jsonb_array_elements(w.payload) WITH ORDINALITY AS p(v,ord) CROSS JOIN LATERAL jsonb_array_elements(p.v->'tasks') WITH ORDINALITY AS t(v,ord)
  LEFT JOIN ravdic_workspace_identity_private.identities i ON i.user_id=a AND i.kind=p_kind AND i.project_local_id=p.v->>'id' AND i.slot=t.ord-1;
 END IF;
 old_n:=jsonb_array_length(entries);
 SELECT count(*) INTO live_count FROM ravdic_workspace_identity_private.identities WHERE user_id=a AND kind=p_kind;
 IF old_n<>h.active_tasks OR live_count<>old_n OR EXISTS(SELECT 1 FROM jsonb_array_elements(entries) e WHERE e->'id'='null'::jsonb) OR (SELECT count(DISTINCT e->>'id') FROM jsonb_array_elements(entries) e)<>old_n
 OR EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.identities i JOIN ravdic_workspace_identity_private.tombstones t ON t.user_id=i.user_id AND t.kind=i.kind AND t.stable_id=i.stable_id WHERE i.user_id=a AND i.kind=p_kind)
 THEN RETURN jsonb_build_object('status','legacy_conflict','kind',p_kind,'revision',w.revision);END IF;
 SELECT e INTO target FROM jsonb_array_elements(entries) e WHERE e->>'id'=tid::text;
 IF action='create' THEN
  IF target IS NOT NULL OR EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.tombstones WHERE user_id=a AND kind=p_kind AND stable_id=tid) THEN RETURN jsonb_build_object('status','task_conflict','kind',p_kind);END IF;
  IF old_n>=10000 THEN RETURN jsonb_build_object('status','limit','kind',p_kind);END IF;
 ELSE
  IF target IS NULL THEN RETURN jsonb_build_object('status','not_found','kind',p_kind);END IF;
  IF action='move' THEN target_value:=target->'value';
  ELSIF action='set_done' THEN target_value:=jsonb_set(target->'value','{done}',p_op->'done',false);END IF;
 END IF;
 IF action IN('create','move') THEN
  IF p_kind='projects' AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(w.payload) project WHERE project->>'id'=dest) THEN RETURN jsonb_build_object('status','not_found','kind',p_kind);END IF;
  insertion_key:=20001;
  IF before_id IS NOT NULL THEN
   SELECT ((e->>'slot')::integer*2)-1 INTO insertion_key FROM jsonb_array_elements(entries) e WHERE e->>'id'=before_id::text AND e->>'project'=dest;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','kind',p_kind);END IF;
  END IF;
 END IF;
 IF action='delete' AND (SELECT count(*) FROM ravdic_workspace_identity_private.tombstones WHERE user_id=a AND kind=p_kind)>=10000 THEN RETURN jsonb_build_object('status','tombstone_limit','kind',p_kind);END IF;
 IF (SELECT count(*) FROM ravdic_workspace_identity_private.mutation_receipts WHERE user_id=a AND kind=p_kind)>=10000 THEN RETURN jsonb_build_object('status','receipt_limit','kind',p_kind);END IF;
 WITH raw AS (
  SELECT e->>'id' AS id,e->>'project' AS project,(e->>'slot')::integer*2 AS sortkey,
   CASE WHEN (e->>'id')=tid::text AND action IN('edit','set_done') THEN target_value ELSE e->'value' END AS val
  FROM jsonb_array_elements(entries) e WHERE NOT ((e->>'id')=tid::text AND action IN('move','delete'))
  UNION ALL SELECT tid::text,dest,insertion_key,target_value WHERE action IN('create','move')
 ), ranked AS (
  SELECT id,project,(row_number() OVER(PARTITION BY project ORDER BY sortkey,id)-1)::integer AS slot,val FROM raw
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'project',project,'slot',slot,'value',val) ORDER BY project COLLATE "C",slot),'[]'::jsonb) INTO next_entries FROM ranked;
 n:=jsonb_array_length(next_entries);
 IF n<>(old_n+CASE WHEN action='create' THEN 1 WHEN action='delete' THEN -1 ELSE 0 END) OR (SELECT count(DISTINCT e->>'id') FROM jsonb_array_elements(next_entries) e)<>n THEN RAISE EXCEPTION 'Mutation projection invariant' USING ERRCODE='55000'; END IF;
 IF p_kind='tasks' THEN
  SELECT jsonb_build_object('names',coalesce(jsonb_agg(e->'value'->'name' ORDER BY (e->>'slot')::integer),'[]'::jsonb),'done',coalesce(jsonb_agg((e->>'slot')::integer ORDER BY (e->>'slot')::integer) FILTER(WHERE e->'value'->'done'='true'::jsonb),'[]'::jsonb)) INTO payload FROM jsonb_array_elements(next_entries) e;
 ELSE
  SELECT coalesce(jsonb_agg(jsonb_set(p.v,'{tasks}',(SELECT coalesce(jsonb_agg(e->'value' ORDER BY (e->>'slot')::integer),'[]'::jsonb) FROM jsonb_array_elements(next_entries) e WHERE e->>'project'=p.v->>'id'),false) ORDER BY p.ord),'[]'::jsonb) INTO payload FROM jsonb_array_elements(w.payload) WITH ORDINALITY AS p(v,ord);
 END IF;
 IF NOT public.ai_mobile_workspace_payload_valid_v1(p_kind,payload) THEN RETURN jsonb_build_object('status','invalid','kind',p_kind);END IF;
 -- The v1 API is the only content writer. Same transaction/lock; any failure below rolls it back.
 a:=ravdic_workspace_identity_private.assert_mutator(p_expected);
 written:=public.ai_mobile_workspace_write_v1(a,p_kind,w.revision,p_mutation,payload);
 IF written->>'status' IS DISTINCT FROM 'saved' OR (written->>'revision')::bigint IS DISTINCT FROM w.revision+1 OR written->>'mutation_id' IS DISTINCT FROM p_mutation::text OR written->'payload' IS DISTINCT FROM payload THEN RAISE EXCEPTION 'Canonical v1 write invariant' USING ERRCODE='55000';END IF;
 next_sig:=sha256(convert_to(payload::text,'UTF8'));
 IF action='delete' THEN INSERT INTO ravdic_workspace_identity_private.tombstones(user_id,kind,stable_id,deleted_revision) VALUES(a,p_kind,tid,w.revision+1);END IF;
 DELETE FROM ravdic_workspace_identity_private.identities WHERE user_id=a AND kind=p_kind;
 GET DIAGNOSTICS affected=ROW_COUNT;IF affected<>old_n THEN RAISE EXCEPTION 'Identity source changed' USING ERRCODE='55000';END IF;
 INSERT INTO ravdic_workspace_identity_private.identities(user_id,kind,project_local_id,slot,stable_id)
 SELECT a,p_kind,e->>'project',(e->>'slot')::integer,(e->>'id')::uuid FROM jsonb_array_elements(next_entries) e;
 GET DIAGNOSTICS affected=ROW_COUNT;IF affected<>n THEN RAISE EXCEPTION 'Identity projection changed' USING ERRCODE='55000';END IF;
 UPDATE ravdic_workspace_identity_private.heads SET revision=w.revision+1,mutation_id=p_mutation,payload_sha256=next_sig,active_tasks=n WHERE user_id=a AND kind=p_kind AND revision=w.revision AND mutation_id=w.mutation_id AND payload_sha256=src_sig;
 GET DIAGNOSTICS affected=ROW_COUNT;IF affected<>1 THEN RAISE EXCEPTION 'Identity revision changed' USING ERRCODE='55000';END IF;
 INSERT INTO ravdic_workspace_identity_private.mutation_receipts(user_id,kind,mutation_id,operation_sha256,applied_revision,task_id) VALUES(a,p_kind,p_mutation,op_sig,w.revision+1,tid);
 a:=ravdic_workspace_identity_private.assert_mutator(p_expected);
 RETURN jsonb_build_object('status','saved','kind',p_kind,'revision',w.revision+1,'mutation_id',p_mutation,'task_id',tid);
END $f$;
REVOKE ALL ON FUNCTION ravdic_workspace_identity_private.assert_mutator(uuid),ravdic_workspace_identity_private.task_value_valid(text,jsonb),ravdic_workspace_identity_private.mutate_current(uuid,text,bigint,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ravdic_workspace_identity_private.mutate_current(uuid,text,bigint,uuid,uuid,jsonb) TO authenticated;
CREATE FUNCTION public.ai_mobile_workspace_identity_mutate_v2(p_expected_user uuid,p_kind text,p_revision bigint,p_expected_mutation uuid,p_mutation uuid,p_operation jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path='' AS $f$
 SELECT ravdic_workspace_identity_private.mutate_current(p_expected_user,p_kind,p_revision,p_expected_mutation,p_mutation,p_operation);
$f$;
REVOKE ALL ON FUNCTION public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb) TO authenticated;
DO $post$ DECLARE t text; r text; BEGIN
 IF (SELECT count(*) FROM ravdic_workspace_identity_private.mutation_control WHERE singleton AND mode='disabled')<>1 OR EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.mutation_pilot_accounts UNION ALL SELECT 1 FROM ravdic_workspace_identity_private.mutation_receipts UNION ALL SELECT 1 FROM ravdic_workspace_identity_private.tombstones)
 OR (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='ravdic_workspace_identity_private' AND c.relkind='r' AND c.relrowsecurity)<>8 THEN RAISE EXCEPTION 'Mutation default closed invariant';END IF;
 FOR r IN SELECT unnest(ARRAY['anon','authenticated','service_role']) LOOP
  FOR t IN SELECT unnest(ARRAY['mutation_control','mutation_pilot_accounts','mutation_receipts','tombstones']) LOOP
   IF has_table_privilege(r,'ravdic_workspace_identity_private.'||t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'Mutation direct grant';END IF;
  END LOOP;
  IF has_function_privilege(r,'public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb)','EXECUTE') IS DISTINCT FROM (r='authenticated')
  OR has_function_privilege(r,'ravdic_workspace_identity_private.mutate_current(uuid,text,bigint,uuid,uuid,jsonb)','EXECUTE') IS DISTINCT FROM (r='authenticated')
  OR has_function_privilege(r,'ravdic_workspace_identity_private.assert_mutator(uuid)','EXECUTE') OR has_function_privilege(r,'ravdic_workspace_identity_private.task_value_valid(text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Mutation RPC grant drift';END IF;
 END LOOP;
 IF (SELECT prosecdef FROM pg_proc WHERE oid='public.ai_mobile_workspace_identity_mutate_v2(uuid,text,bigint,uuid,uuid,jsonb)'::regprocedure) THEN RAISE EXCEPTION 'Unexpected definer wrapper';END IF;
END $post$;
COMMIT;
