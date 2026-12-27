#!/usr/bin/env bash
set -euo pipefail
: "${SYNC_PG_CONTAINER:?isolated postgres service container required}"
q() { docker exec -i "$SYNC_PG_CONTAINER" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d sync_fixture "$@"; }
[ "$(q -c 'select current_database()')" = sync_fixture ]
sql="set role authenticated; select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false); select public.ai_sync_import_v1('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','chat','concurrent','{\"title\":\"concurrent fixture\",\"model\":\"chatgpt\"}',true,false);"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/a" "$tmp/b"; rmdir "$tmp"' EXIT
q -c "$sql" >"$tmp/a" & pa=$!
q -c "$sql" >"$tmp/b" & pb=$!
wait "$pa"; wait "$pb"
python3 - "$tmp/a" "$tmp/b" <<'PY'
import json,sys
a,b=[json.loads(open(p).read().strip().splitlines()[-1]) for p in sys.argv[1:]]
assert {a['status'],b['status']}=={'created','replayed'}, (a,b)
assert a['id']==b['id'], (a,b)
PY
[ "$(q -c "select count(*) from public.ai_chats where title='concurrent fixture'")" = 1 ]
[ "$(q -c "select count(*) from public.ai_sync_import_map where local_id='concurrent'")" = 1 ]
echo 'PASS two concurrent independent sessions create exactly one chat and one immutable map'
