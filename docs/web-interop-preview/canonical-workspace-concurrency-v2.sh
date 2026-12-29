#!/usr/bin/env bash
set -euo pipefail
export PGDATABASE=ravdic_workspace_receipt_fixture
ps=(psql -X -qAt -h 127.0.0.1 -U postgres -d "$PGDATABASE" -v ON_ERROR_STOP=1)
[[ "$("${ps[@]}" -c "select current_database()")" == "$PGDATABASE" ]]
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# Two real PostgreSQL sessions contend for one revision, on a stable task ID.
# The stale move cannot resurrect the deleted task.
"${ps[@]}" >"$tmp/delete" <<'SQL' &
BEGIN;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',true),set_config('fixture.valid_session','yes',true);
SET LOCAL ROLE authenticated;
SELECT public.ai_shared_workspace_apply_v2('11111111-1111-4111-8111-111111111111',10,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab01','{"action":"task_delete","id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04","confirmed":true}'::jsonb)->>'state';
SELECT pg_sleep(2);
COMMIT;
SQL
first=$!
# Wait until the writer actually holds the per-owner transaction advisory lock.
held=false
for _ in $(seq 1 50); do
  if grep -qx saved "$tmp/delete" 2>/dev/null; then held=true; break; fi
  # The psql output can be buffered, so also check the live lock in this fixture.
  if [[ "$("${ps[@]}" -c "SELECT count(*) FROM pg_locks WHERE locktype='advisory' AND database=(SELECT oid FROM pg_database WHERE datname=current_database()) AND granted")" != "0" ]]; then held=true; break; fi
  sleep 0.1
done
[[ "$held" == true ]]
"${ps[@]}" >"$tmp/move" <<'SQL'
BEGIN;
SELECT set_config('fixture.requester','11111111-1111-4111-8111-111111111111',true),set_config('fixture.valid_session','yes',true);
SET LOCAL ROLE authenticated;
SELECT public.ai_shared_workspace_apply_v2('11111111-1111-4111-8111-111111111111',10,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab02','{"action":"task_patch","id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04","patch":{"projectId":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01"}}'::jsonb)->>'state';
COMMIT;
SQL
wait "$first"
grep -qx saved "$tmp/delete"
grep -qx conflict "$tmp/move"
"${ps[@]}" <<'SQL'
DO $f$ BEGIN
 IF (SELECT revision FROM ravdic_shared_route_private.workspace_heads WHERE user_id='11111111-1111-4111-8111-111111111111')<>11
 OR EXISTS(SELECT 1 FROM public.ai_tasks WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04')
 OR NOT EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_tombstones WHERE entity_kind='task' AND entity_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa04' AND deleted_revision=11)
 OR EXISTS(SELECT 1 FROM ravdic_shared_route_private.workspace_receipts WHERE mutation_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaab02') THEN RAISE EXCEPTION 'concurrent stale move violated tombstone';END IF;
 RAISE NOTICE 'SHARED_WORKSPACE_CONCURRENT_CAS_PASS independent PostgreSQL sessions, delete wins, stale move blocked, no duplicate receipt';
END $f$;
SQL
