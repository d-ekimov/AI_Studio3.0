#!/bin/bash
set -euo pipefail
pg="$PG_CONTAINER"
p() { docker exec -i "$pg" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d ravdic_lossless_bridge_fixture "$@"; }
owner=10000000-0000-4000-8000-000000000001
chat=20000000-0000-4000-8000-000000000007
ticket="$(p <<'SQL' | tail -n1
SET ROLE envelope_reader;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
SELECT canonical_fixture.preview('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000007');
SQL
)"
[[ "$ticket" == *'"state": "ready"'* ]]
p >/tmp/canonical-race-writer.log <<'SQL' &
BEGIN;
SELECT canonical_fixture.lock_entity('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000007');
UPDATE envelope_fixture.ai_messages SET content='Race changed' WHERE id='60000000-0000-4000-8000-000000000015';
SELECT pg_sleep(2);
COMMIT;
SQL
writer=$!
for i in $(seq 1 40); do
  [[ "$(p -c "SELECT count(*) FROM pg_locks WHERE locktype='advisory' AND granted")" != "0" ]] && break
  sleep .05
done
[[ "$(p -c "SELECT count(*) FROM pg_locks WHERE locktype='advisory' AND granted")" != "0" ]]
result="$(p -v ticket="$ticket" <<'SQL' | tail -n1
SET ROLE envelope_reader;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
SELECT canonical_fixture.seed('10000000-0000-4000-8000-000000000001',:'ticket'::jsonb,'70000000-0000-4000-8000-000000000018',true)->>'state';
SQL
)"
wait "$writer"
[[ "$result" == stale ]]
[[ "$(p -c "SELECT count(*) FROM canonical_fixture.records WHERE chat_id='20000000-0000-4000-8000-000000000007'")" == 0 ]]
echo CANONICAL_NATIVE_RACE_STALE_SOURCE_PASS
