#!/usr/bin/env bash
set -euo pipefail
: "${PG_CONTAINER:?fixture container only}"
db=ravdic_workspace_identity_fixture; tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
psql_native(){ docker exec -i "$PG_CONTAINER" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d "$db" "$@"; }
[[ "$(psql_native -c "select ((current_database()='ravdic_workspace_identity_fixture') and inet_server_addr() is null)::text")" == true ]]
owner=10000000-0000-4000-8000-000000000002
task=30000000-0000-4000-8000-000000000001
m1=40000000-0000-4000-8000-000000000031
m2=40000000-0000-4000-8000-000000000032
m3=40000000-0000-4000-8000-000000000033
# Synthetic setup only; B retains a single task and adds a second own project.
psql_native -c "INSERT INTO task_fixture.project VALUES('$owner','second-own',1,'Second','desc','notes','instructions',false); UPDATE task_fixture.project_workspace w SET payload=task_fixture.project_list_payload(w.user_id) WHERE user_id='$owner';"
job(){
 local rev="$1" mut="$2" op="$3" out="$4"
 psql_native -c "BEGIN; SET ROLE task_actor; SELECT set_config('request.jwt.claim.sub','$owner',false); SELECT task_fixture.apply_project_task('$owner',$rev,'$mut','$op'::jsonb)->>'state'; SELECT pg_sleep(1); COMMIT;" > "$out"
}
job 1 "$m1" "{\"action\":\"move\",\"id\":\"$task\",\"projectId\":\"second-own\",\"beforeId\":null}" "$tmp/move" & p1=$!
job 1 "$m2" "{\"action\":\"delete\",\"id\":\"$task\"}" "$tmp/delete" & p2=$!
wait "$p1"; wait "$p2"
[[ "$(cat "$tmp/move" "$tmp/delete" | grep -c '^saved$')" == 1 ]]
[[ "$(cat "$tmp/move" "$tmp/delete" | grep -c '^conflict$')" == 1 ]]
[[ "$(psql_native -c "select revision::text||':'||(select count(*) from task_fixture.project_receipt r where r.user_id=w.user_id)::text from task_fixture.project_workspace w where user_id='$owner'")" == '2:1' ]]
if grep -q '^saved$' "$tmp/move"; then
 [[ "$(psql_native -c "select project_id||':'||slot::text from task_fixture.project_task where user_id='$owner' and id='$task'")" == 'second-own:0' ]]
 job 2 "$m3" "{\"action\":\"delete\",\"id\":\"$task\"}" "$tmp/final"
 grep -qx saved "$tmp/final"
fi
[[ "$(psql_native -c "select (name is null and project_id is null and slot is null and deleted_revision is not null)::text from task_fixture.project_task where user_id='$owner' and id='$task'")" == true ]]
[[ "$(psql_native -c "select revision from task_fixture.project_workspace where user_id='10000000-0000-4000-8000-000000000001'")" == 5 ]]
echo PROJECT_TASK_NATIVE_RACE_PASS
