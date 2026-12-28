#!/usr/bin/env bash
set -euo pipefail
: "${PG_CONTAINER:?fixture container only}"
db=ravdic_workspace_identity_fixture
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
psql_native(){ docker exec -i "$PG_CONTAINER" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d "$db" "$@"; }
# Guard before any fixture write.
[[ "$(psql_native -c "select ((current_database()='ravdic_workspace_identity_fixture') and inet_server_addr() is null)::text")" == true ]]
owner=10000000-0000-4000-8000-000000000002
task=30000000-0000-4000-8000-000000000001
mut1=40000000-0000-4000-8000-000000000011
mut2=40000000-0000-4000-8000-000000000012
mut3=40000000-0000-4000-8000-000000000013
job(){
 local rev="$1" mut="$2" op="$3" out="$4"
 psql_native -c "BEGIN; SET ROLE task_actor; SELECT set_config('request.jwt.claim.sub','$owner',false); SELECT task_fixture.apply_task('$owner',$rev,'$mut','$op'::jsonb)->>'state'; SELECT pg_sleep(1); COMMIT;" > "$out"
}
job 1 "$mut1" "{\"action\":\"rename\",\"id\":\"$task\",\"name\":\"first\"}" "$tmp/one" & p1=$!
job 1 "$mut2" "{\"action\":\"rename\",\"id\":\"$task\",\"name\":\"second\"}" "$tmp/two" & p2=$!
wait "$p1"; wait "$p2"
[[ "$(cat "$tmp/one" "$tmp/two" | grep -c '^saved$')" == 1 ]]
[[ "$(cat "$tmp/one" "$tmp/two" | grep -c '^conflict$')" == 1 ]]
[[ "$(psql_native -c "select revision::text||':'||(select count(*) from task_fixture.mutation_receipt r where r.user_id=w.user_id)::text from task_fixture.workspace w where user_id='$owner'")" == 2:1 ]]
same="{\"action\":\"set_done\",\"id\":\"$task\",\"done\":true}"
job 2 "$mut3" "$same" "$tmp/three" & p3=$!
job 2 "$mut3" "$same" "$tmp/four" & p4=$!
wait "$p3"; wait "$p4"
[[ "$(cat "$tmp/three" "$tmp/four" | grep -c '^saved$')" == 1 ]]
[[ "$(cat "$tmp/three" "$tmp/four" | grep -c '^replayed$')" == 1 ]]
[[ "$(psql_native -c "select revision::text||':'||(select count(*) from task_fixture.mutation_receipt r where r.user_id=w.user_id)::text||':'||(payload->'done')::text from task_fixture.workspace w where user_id='$owner'")" == '3:2:[0]' ]]
[[ "$(psql_native -c "select revision from task_fixture.workspace where user_id='10000000-0000-4000-8000-000000000001'")" == 5 ]]
echo STABLE_TASK_NATIVE_CONCURRENCY_PASS
