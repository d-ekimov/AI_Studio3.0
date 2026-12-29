#!/bin/bash
set -euo pipefail
pg="$PG_CONTAINER"
p() { docker exec -i "$pg" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d ravdic_lossless_bridge_fixture "$@"; }
one(){ p -v request="$1" -v msg="$2" <<'SQL' | tail -n1
SET ROLE legacy_client;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
SELECT shared_fixture.prepare_turn('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000030',1,:'request'::uuid,:'msg'::uuid,'Concurrent question',true)->>'state';
SQL
}
one 70000000-0000-4000-8000-000000000061 60000000-0000-4000-8000-000000000061 >/tmp/turn-race-a.out & a=$!
one 70000000-0000-4000-8000-000000000062 60000000-0000-4000-8000-000000000062 >/tmp/turn-race-b.out & b=$!
wait "$a";wait "$b"
[[ "$(cat /tmp/turn-race-a.out /tmp/turn-race-b.out | sort | tr '\n' ' ')" == 'busy prepared ' ]]
[[ "$(p -c "SELECT count(*) FROM envelope_fixture.ai_messages WHERE chat_id='20000000-0000-4000-8000-000000000030'")" == 1 ]]
[[ "$(p -c "SELECT count(*) FROM shared_fixture.turns WHERE chat_id='20000000-0000-4000-8000-000000000030'")" == 1 ]]
echo SHARED_TURN_NATIVE_TWO_DEVICES_ONE_PREPARE_PASS
