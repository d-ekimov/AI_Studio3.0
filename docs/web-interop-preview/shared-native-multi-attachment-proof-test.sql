\set ON_ERROR_STOP on
\ir shared-multi-bridge-test.sql
-- Additional exact column shape from the read-only native schema; synthetic rows only.
ALTER TABLE public.multi_rounds ADD COLUMN attempt_id uuid,ADD COLUMN step_cursor integer,ADD COLUMN steps jsonb;
CREATE SCHEMA storage;
CREATE TABLE storage.objects(id uuid PRIMARY KEY,bucket_id text,name text,version text,metadata jsonb);
CREATE FUNCTION ravdic_shared_route_private.bucket_unversioned() RETURNS boolean LANGUAGE sql STABLE AS $f$ SELECT true $f$;
CREATE FUNCTION ravdic_shared_route_private.assert_service_claim_owner(p_owner uuid,p_session uuid,p_aal text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN IF p_owner IS DISTINCT FROM '11111111-1111-4111-8111-111111111111'::uuid OR p_session IS DISTINCT FROM 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81'::uuid OR p_aal IS DISTINCT FROM 'aal2' THEN RAISE EXCEPTION 'fixture session denied' USING ERRCODE='42501';END IF;END $f$;
\ir shared-native-multi-attachment-proof-candidate.sql
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf02';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf03';m uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf04';at uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf05';o uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf06';p text;d jsonb;BEGIN
 p:=a::text||'/multi/'||c::text||'/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf07.txt';d:=jsonb_build_object('path',p,'name','fixture.txt','mime','text/plain','size',12);
 INSERT INTO public.multi_memory_chats(id,user_id,title)VALUES(c,a,'rich native fixture');
 INSERT INTO public.multi_memory_branches(id,chat_id,user_id)VALUES(b,c,a);
 INSERT INTO public.multi_rounds(id,user_id,chat_id,branch_id,plan,status,attempt_id,step_cursor,steps)VALUES(r,a,c,b,jsonb_build_object('attachments',jsonb_build_array(d)),'claimed',at,0,'[{"status":"preparing"}]');
 INSERT INTO public.multi_memory_messages(id,branch_id,chat_id,user_id,sequence_no,role,content,round_id,attachments)VALUES(m,b,c,a,0,'user','typed question',r,jsonb_build_array(d));
 INSERT INTO storage.objects VALUES(o,'chat-attachments',p,'object-receipt','{"size":12,"mimetype":"text/plain"}');
 INSERT INTO ravdic_shared_route_private.native_multi_attachments VALUES(a,c,b,r,m,p,'fixture.txt','text/plain',12,repeat('a',64),o,'object-receipt');
 PERFORM set_config('fixture.native_rich_path',p,false);
END $f$;
SET ROLE service_role;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_attachment_proof_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf02','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf03','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf05',current_setting('fixture.native_rich_path'),'fixture.txt','text/plain',12);
 IF x->>'state'<>'denied' THEN RAISE EXCEPTION 'default enabled';END IF;
END $f$;
RESET ROLE;
UPDATE ravdic_shared_route_private.control SET native_multi_attachments_ready=true;
SET ROLE service_role;
DO $f$ DECLARE a uuid:='11111111-1111-4111-8111-111111111111';c uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01';b uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf02';r uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf03';at uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf05';s uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81';p text:=current_setting('fixture.native_rich_path');x jsonb;BEGIN
 x:=public.multi_041_attachment_proof_v2(a,s,'aal2',c,b,r,at,p,'fixture.txt','text/plain',12);
 IF x->>'state'<>'ready' OR x->>'sha256'<>repeat('a',64) THEN RAISE EXCEPTION 'proof not ready: %',x;END IF;
 x:=public.multi_041_attachment_proof_v2(a,s,'aal2',c,b,r,gen_random_uuid(),p,'fixture.txt','text/plain',12);IF x->>'state'<>'denied' THEN RAISE EXCEPTION 'wrong attempt';END IF;
 x:=public.multi_041_attachment_proof_v2(a,s,'aal2',c,gen_random_uuid(),r,at,p,'fixture.txt','text/plain',12);IF x->>'state'<>'denied' THEN RAISE EXCEPTION 'wrong branch';END IF;
 x:=public.multi_041_attachment_proof_v2(a,s,'aal2',c,b,r,at,p,'fixture.txt','text/plain',13);IF x->>'state'<>'denied' THEN RAISE EXCEPTION 'wrong size';END IF;
 BEGIN PERFORM public.multi_041_attachment_proof_v2('22222222-2222-4222-8222-222222222222',s,'aal2',c,b,r,at,p,'fixture.txt','text/plain',12);RAISE EXCEPTION 'foreign user allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
UPDATE storage.objects SET version='replaced' WHERE name=current_setting('fixture.native_rich_path');
SET ROLE service_role;
DO $f$ DECLARE x jsonb;BEGIN
 x:=public.multi_041_attachment_proof_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf02','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf03','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf05',current_setting('fixture.native_rich_path'),'fixture.txt','text/plain',12);
 IF x->>'state'<>'denied' THEN RAISE EXCEPTION 'replacement allowed';END IF;
 BEGIN DELETE FROM public.multi_memory_chats WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01';RAISE EXCEPTION 'orphan file allowed';EXCEPTION WHEN foreign_key_violation THEN NULL;END;
END $f$;
RESET ROLE;
SET ROLE authenticated;
DO $f$ BEGIN
 BEGIN PERFORM public.multi_041_attachment_proof_v2('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa81','aal2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf01','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf02','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf03','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaf05',current_setting('fixture.native_rich_path'),'fixture.txt','text/plain',12);RAISE EXCEPTION 'client proof exposed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $f$;
RESET ROLE;
DO $f$ BEGIN RAISE NOTICE 'SHARED_NATIVE_MULTI_ATTACHMENT_PROOF_PASS exact owner, preparing attempt, immutable message and storage version, no client access or orphan delete';END $f$;
