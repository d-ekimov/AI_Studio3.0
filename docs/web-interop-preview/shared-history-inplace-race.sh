#!/bin/bash
set -euo pipefail
pg="$PG_CONTAINER"
p() { docker exec -i "$pg" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d ravdic_lossless_bridge_fixture "$@"; }
one(){ p -v mutation="$1" -v msg="$2" <<'SQL' | tail -n1
SET ROLE legacy_client;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
SELECT shared_fixture.mutate('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000024',1,:'mutation'::uuid,'append_user','Concurrent fixture',:'msg'::uuid)->>'state';
SQL
}
one 70000000-0000-4000-8000-000000000031 60000000-0000-4000-8000-000000000031 >/tmp/shared-race-a.out & a=$!
one 70000000-0000-4000-8000-000000000032 60000000-0000-4000-8000-000000000032 >/tmp/shared-race-b.out & b=$!
wait "$a";wait "$b"
[[ "$(cat /tmp/shared-race-a.out /tmp/shared-race-b.out | sort | tr '\n' ' ')" == 'conflict updated ' ]]
[[ "$(p -c "SELECT count(*) FROM envelope_fixture.ai_messages WHERE chat_id='20000000-0000-4000-8000-000000000024'")" == 1 ]]
[[ "$(p -c "SELECT revision FROM shared_fixture.revisions WHERE chat_id='20000000-0000-4000-8000-000000000024'")" == 2 ]]
echo SHARED_INPLACE_NATIVE_TWO_WRITERS_CAS_PASS
