#!/usr/bin/env bash
# Disposable socket fixture only. Demonstrates the exact v1 advisory lock is shared by enrollment.
set -euo pipefail
pg(){ docker exec -i "$PG_CONTAINER" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d sync_fixture "$@"; }
pg <<'SQL'
DO $g$ BEGIN IF current_database()<>'sync_fixture' OR inet_server_addr() IS NOT NULL THEN RAISE EXCEPTION 'fixture only';END IF;END $g$;
UPDATE auth.sessions SET aal='aal2' WHERE id='22222222-2222-4222-8222-222222222229';
INSERT INTO ravdic_workspace_identity_private.pilot_accounts VALUES('22222222-2222-4222-8222-222222222222',true,clock_timestamp()+interval '1 hour');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
DO $g$ BEGIN IF public.ai_mobile_workspace_write_v1('22222222-2222-4222-8222-222222222222','tasks',0,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','{"names":["Synthetic initial"],"done":[]}')->>'status'<>'saved' THEN RAISE EXCEPTION 'fixture seed';END IF;END $g$;
SQL
dir=$(mktemp -d)
writer=''
cleanup(){ if [[ -n "$writer" ]];then wait "$writer" || true;fi; rm -f -- "$dir/writer";rmdir -- "$dir"; }
trap cleanup EXIT
pg >"$dir/writer" <<'SQL' &
SET application_name='workspace-v1-identity-race';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
BEGIN;
DO $g$ BEGIN IF public.ai_mobile_workspace_write_v1('22222222-2222-4222-8222-222222222222','tasks',1,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb2','{"names":["Synthetic changed"],"done":[]}')->>'status'<>'saved' THEN RAISE EXCEPTION 'fixture writer';END IF;END $g$;
SELECT pg_sleep(5);
COMMIT;
SQL
writer=$!
ready=0
for attempt in $(seq 1 30);do
 if [[ "$(pg -c "SELECT EXISTS(SELECT 1 FROM pg_locks l JOIN pg_stat_activity a ON a.pid=l.pid WHERE l.locktype='advisory' AND l.granted AND a.application_name='workspace-v1-identity-race')" )" == t ]];then ready=1;break;fi
 sleep 0.1
done
[[ "$ready" == 1 ]] || { echo V1_LOCK_NOT_OBSERVED;exit 1; }
pg <<'SQL'
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
SELECT set_config('request.jwt.claims','{"role":"authenticated","session_id":"22222222-2222-4222-8222-222222222229","aal":"aal2"}',false);
DO $g$ DECLARE r jsonb;BEGIN
 r:=public.ai_mobile_workspace_identity_enroll_v2('22222222-2222-4222-8222-222222222222','tasks',1,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1');
 IF r->>'status'<>'conflict' OR r->>'revision'<>'2' THEN RAISE EXCEPTION 'Enroll observed stale v1 workspace';END IF;
END $g$;
RESET ROLE;
DO $g$ BEGIN IF EXISTS(SELECT 1 FROM ravdic_workspace_identity_private.heads WHERE user_id='22222222-2222-4222-8222-222222222222') THEN RAISE EXCEPTION 'Race allocated stale identity';END IF;END $g$;
SQL
wait "$writer"
writer=''
echo WORKSPACE_V1_WRITER_VS_IDENTITY_ENROLLMENT_LOCK_PASS
