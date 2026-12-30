#!/usr/bin/env bash
# Disposable database socket only. Exact v2 versus v2 and v1 versus v2 transaction races.
set -euo pipefail
pg(){ docker exec -i "$PG_CONTAINER" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d sync_fixture "$@"; }
pg <<'SQL'
DO $g$ BEGIN IF current_database()<>'sync_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'fixture only';END IF;END $g$;
INSERT INTO ravdic_workspace_identity_private.pilot_accounts VALUES('22222222-2222-4222-8222-222222222222',true,clock_timestamp()+interval '1 hour');
INSERT INTO ravdic_workspace_identity_private.mutation_pilot_accounts VALUES('22222222-2222-4222-8222-222222222222',true,clock_timestamp()+interval '1 hour');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
DO $g$ BEGIN IF public.ai_mobile_workspace_identity_enroll_v2('22222222-2222-4222-8222-222222222222','projects',1,'40000000-0000-4000-8000-000000000201')->>'status'<>'ready' THEN RAISE EXCEPTION 'race fixture enroll';END IF;END $g$;
SQL
tid="$(pg -c "select stable_id from ravdic_workspace_identity_private.identities where user_id='22222222-2222-4222-8222-222222222222' and kind='projects' and project_local_id='foreign-only' and slot=0")"
[[ "$tid" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]
dir=$(mktemp -d)
writer=''
cleanup(){ if [[ -n "$writer" ]];then wait "$writer" || true;fi; rm -f -- "$dir/writer" "$dir/legacy";rmdir -- "$dir"; }
trap cleanup EXIT
wait_for_lock(){
 local app="$1" ready=0
 for attempt in $(seq 1 30);do
  if [[ "$(pg -c "SELECT EXISTS(SELECT 1 FROM pg_locks l JOIN pg_stat_activity a ON a.pid=l.pid WHERE l.locktype='advisory' AND l.granted AND a.application_name='$app')" )" == t ]];then ready=1;break;fi
  sleep 0.1
 done
 [[ "$ready" == 1 ]] || { echo V1_LOCK_NOT_OBSERVED;exit 1; }
}
pg -v tid="$tid" >"$dir/writer" <<'SQL' &
SET application_name='workspace-v2-mutation-race';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
SELECT set_config('fixture.task_id',:'tid',false);
BEGIN;
DO $g$ BEGIN IF public.ai_mobile_workspace_identity_mutate_v2('22222222-2222-4222-8222-222222222222','projects',1,'40000000-0000-4000-8000-000000000201','40000000-0000-4000-8000-000000000202',jsonb_build_object('action','move','id',current_setting('fixture.task_id'),'projectId','foreign-dest','beforeId',NULL))->>'status'<>'saved' THEN RAISE EXCEPTION 'race move not saved';END IF;END $g$;
SELECT pg_sleep(5);
COMMIT;
SQL
writer=$!
wait_for_lock workspace-v2-mutation-race
pg -v tid="$tid" <<'SQL'
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
SELECT set_config('fixture.task_id',:'tid',false);
DO $g$ DECLARE r jsonb;BEGIN
 r:=public.ai_mobile_workspace_identity_mutate_v2('22222222-2222-4222-8222-222222222222','projects',1,'40000000-0000-4000-8000-000000000201','40000000-0000-4000-8000-000000000203',jsonb_build_object('action','delete','id',current_setting('fixture.task_id')));
 IF r->>'status'<>'conflict' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'Concurrent stale delete';END IF;
END $g$;
RESET ROLE;
DO $g$ BEGIN IF (SELECT count(*) FROM ravdic_workspace_identity_private.identities WHERE user_id='22222222-2222-4222-8222-222222222222' AND project_local_id='foreign-dest' AND stable_id=current_setting('fixture.task_id')::uuid)<>1 OR EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.tombstones WHERE user_id='22222222-2222-4222-8222-222222222222') THEN RAISE EXCEPTION 'Race moved UUID lost or tombstone written';END IF;END $g$;
SQL
wait "$writer";writer=''
echo WORKSPACE_V2_MOVE_VS_DELETE_CAS_RACE_PASS
pg >"$dir/legacy" <<'SQL' &
SET application_name='workspace-v1-v2-mutation-race';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
BEGIN;
DO $g$ DECLARE a uuid:='22222222-2222-4222-8222-222222222222';p jsonb;BEGIN
 p:=public.ai_mobile_workspace_read_v1(a,'projects')->'payload';
 p:=jsonb_set(p,'{1,tasks,0,name}','"Legacy changed after move"');
 IF public.ai_mobile_workspace_write_v1(a,'projects',2,'40000000-0000-4000-8000-000000000204',p)->>'status'<>'saved' THEN RAISE EXCEPTION 'Legacy race not saved';END IF;
END $g$;
SELECT pg_sleep(5);
COMMIT;
SQL
writer=$!
wait_for_lock workspace-v1-v2-mutation-race
pg -v tid="$tid" <<'SQL'
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
SELECT set_config('fixture.task_id',:'tid',false);
DO $g$ DECLARE r jsonb;BEGIN
 r:=public.ai_mobile_workspace_identity_mutate_v2('22222222-2222-4222-8222-222222222222','projects',2,'40000000-0000-4000-8000-000000000202','40000000-0000-4000-8000-000000000205',jsonb_build_object('action','set_done','id',current_setting('fixture.task_id'),'done',true));
 IF r->>'status'<>'legacy_conflict' OR r->>'revision'<>'3' THEN RAISE EXCEPTION 'V2 raced stale projection';END IF;
END $g$;
RESET ROLE;
DO $g$ BEGIN IF (SELECT revision FROM ravdic_workspace_identity_private.heads WHERE user_id='22222222-2222-4222-8222-222222222222' AND kind='projects')<>2 OR (SELECT revision FROM public.ai_mobile_workspace_records WHERE user_id='22222222-2222-4222-8222-222222222222' AND kind='projects')<>3 OR (SELECT count(*) FROM ravdic_workspace_identity_private.mutation_receipts WHERE user_id='22222222-2222-4222-8222-222222222222')<>1 THEN RAISE EXCEPTION 'Legacy race modified v2 metadata';END IF;END $g$;
SQL
wait "$writer";writer=''
echo WORKSPACE_V1_WRITER_VS_V2_MUTATION_LOCK_PASS
