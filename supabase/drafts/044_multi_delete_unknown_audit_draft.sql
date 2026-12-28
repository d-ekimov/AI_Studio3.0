-- REVIEW DRAFT ONLY. Add minimal unknown-attempt audit before existing scoped deletion.
-- No production activation; rehearsed in isolated local PostgreSQL; ends ROLLBACK.
\set ON_ERROR_STOP on
BEGIN;
DO $pre$ BEGIN
 IF to_regnamespace('ravdic_multi_delete_audit_private') IS NOT NULL OR to_regprocedure('public.multi_041_delete(uuid,uuid[])') IS NULL OR to_regprocedure('public.ravdic_write_audit_event(uuid,text,text,text,text,jsonb)') IS NULL OR to_regclass('public.ravdic_audit_log') IS NULL THEN RAISE EXCEPTION 'Deletion audit preflight drift';END IF;
END $pre$;
CREATE SCHEMA ravdic_multi_delete_audit_private;
REVOKE ALL ON SCHEMA ravdic_multi_delete_audit_private FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ravdic_multi_delete_audit_private.retain_unknown(p_user uuid,p_chats uuid[]) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE rec record; n integer:=0; item uuid; event uuid;
BEGIN
 IF p_user IS NULL OR p_chats IS NULL OR cardinality(p_chats)<1 OR cardinality(p_chats)<>(SELECT count(distinct x) FROM unnest(p_chats) x) THEN RAISE EXCEPTION 'invalid_chats';END IF;
 -- Same lock order as multi_041_delete; this helper is safe even if service calls it independently.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text,42));
 FOR item IN SELECT x FROM unnest(p_chats) x ORDER BY x LOOP PERFORM pg_advisory_xact_lock(hashtextextended(item::text,41));END LOOP;
 IF cardinality(p_chats)<>(SELECT count(*) FROM public.multi_memory_chats WHERE user_id=p_user AND id=ANY(p_chats)) THEN RAISE EXCEPTION 'chat_scope';END IF;
 IF EXISTS(SELECT 1 FROM public.multi_rounds WHERE chat_id=ANY(p_chats) AND user_id=p_user AND status IN('ready','claimed','settlement_unknown')) THEN RAISE EXCEPTION 'round_pending';END IF;
 FOR rec IN SELECT a.id,a.round_id,a.model_id,a.step_index,a.status,a.reason,a.provider_ref,a.http_status,a.reported_model,a.started_at,a.sent_at,a.finished_at
   FROM public.multi_041_attempts a JOIN public.multi_rounds r ON r.id=a.round_id WHERE r.user_id=p_user AND r.chat_id=ANY(p_chats) AND a.status='unknown' ORDER BY a.id
 LOOP
  -- Earlier operator-assisted unknown deletion used round target with the same attempt UUID.
  IF EXISTS(SELECT 1 FROM public.ravdic_audit_log l WHERE l.actor_user_id=p_user AND l.action_key IN('ai_studio.multi_unknown_acknowledged_for_delete','ai_studio.multi_unknown_preserved_on_user_delete') AND l.details->>'attempt_id'=rec.id::text) THEN CONTINUE;END IF;
  event:=public.ravdic_write_audit_event(p_user,'ai_studio.multi_unknown_preserved_on_user_delete','multi_attempt',rec.id::text,'success',
   jsonb_build_object('performed_by','owner_confirmed_delete','attempt_id',rec.id,'round_id',rec.round_id,
    'model_id',CASE WHEN rec.model_id ~ '^[a-z0-9][a-z0-9-]{0,80}$' THEN rec.model_id ELSE 'unverified_model' END,
    'step_index',rec.step_index,'original_status','unknown',
    'original_reason',CASE WHEN rec.reason ~ '^[a-z0-9_]{1,80}$' THEN rec.reason ELSE 'unverified_reason' END,
    'provider_ref',CASE WHEN rec.provider_ref ~ '^[A-Za-z0-9._:/-]{1,160}$' THEN rec.provider_ref END,
    'provider_ref_unverified',rec.provider_ref IS NOT NULL AND rec.provider_ref !~ '^[A-Za-z0-9._:/-]{1,160}$',
    'http_status',CASE WHEN rec.http_status BETWEEN 100 AND 599 THEN rec.http_status END,
    'reported_model',CASE WHEN rec.reported_model ~ '^[A-Za-z0-9._:/-]{1,160}$' THEN rec.reported_model END,
    'started_at',rec.started_at,'sent_at',rec.sent_at,'finished_at',rec.finished_at,
    'historical_cost_unknown',true,'no_retry',true,'no_refund',true));
  IF event IS NULL THEN RAISE EXCEPTION 'audit_not_confirmed';END IF;n:=n+1;
 END LOOP;
 RETURN n;
END $f$;
REVOKE ALL ON FUNCTION ravdic_multi_delete_audit_private.retain_unknown(uuid,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA ravdic_multi_delete_audit_private TO service_role;
GRANT EXECUTE ON FUNCTION ravdic_multi_delete_audit_private.retain_unknown(uuid,uuid[]) TO service_role;
CREATE OR REPLACE FUNCTION public.multi_041_delete(p_user uuid, p_chats uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare item uuid;n int;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_user::text,42));
 if p_chats is null then select coalesce(array_agg(id),'{}'::uuid[]) into p_chats from public.multi_memory_chats where user_id=p_user;end if;
 n:=cardinality(p_chats);if n=0 then return 0;end if;
 if n<>(select count(distinct x) from unnest(p_chats) x) then raise exception 'invalid_chats';end if;
 for item in select x from unnest(p_chats) x order by x loop perform pg_advisory_xact_lock(hashtextextended(item::text,41));end loop;
 if n<>(select count(*) from public.multi_memory_chats where id=any(p_chats) and user_id=p_user) then raise exception 'chat_scope';end if;
 if exists(select 1 from public.multi_rounds where chat_id=any(p_chats) and user_id=p_user and status in ('ready','claimed','settlement_unknown')) then raise exception 'round_pending';end if;
 perform ravdic_multi_delete_audit_private.retain_unknown(p_user,p_chats);
 delete from public.multi_memory_chats where id=any(p_chats) and user_id=p_user;
 get diagnostics n=row_count;return n;
end $function$;

REVOKE ALL ON FUNCTION public.multi_041_delete(uuid,uuid[]) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.multi_041_delete(uuid,uuid[]) TO service_role;
DO $post$ BEGIN
 IF has_function_privilege('authenticated','ravdic_multi_delete_audit_private.retain_unknown(uuid,uuid[])','execute') OR has_function_privilege('anon','ravdic_multi_delete_audit_private.retain_unknown(uuid,uuid[])','execute') OR NOT has_function_privilege('service_role','ravdic_multi_delete_audit_private.retain_unknown(uuid,uuid[])','execute') THEN RAISE EXCEPTION 'Audit helper privilege drift';END IF;
END $post$;
ROLLBACK;
