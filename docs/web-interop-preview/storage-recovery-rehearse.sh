#!/usr/bin/env bash
# Isolated CI only. Native DB restore plus real synthetic file bytes and exact deletion replay.
set -euo pipefail
umask 077
: "${PG_CONTAINER:?CI container required}"
src=ravdic_storage_recovery_source; dst=ravdic_storage_recovery_restore
p(){ local db="$1";shift;docker exec -i "$PG_CONTAINER" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d "$db" "$@"; }
[[ "$(p "$src" -c "select (current_database()='ravdic_storage_recovery_source' and inet_server_addr() is null)::text")" == true ]]
tmp="$(mktemp -d)";trap 'docker exec "$PG_CONTAINER" dropdb -U postgres --if-exists "$dst" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
root="$tmp/source-objects";archive="$tmp/archive-objects";restored="$tmp/restored-objects";mkdir -p "$root" "$archive" "$restored"
a=10000000-0000-4000-8000-000000000001; b=10000000-0000-4000-8000-000000000002
c1=20000000-0000-4000-8000-000000000001;c2=20000000-0000-4000-8000-000000000002;c3=20000000-0000-4000-8000-000000000003
f1="$a/chat/$c1/40000000-0000-4000-8000-000000000001.bin"; f2="$a/chat/$c2/40000000-0000-4000-8000-000000000002.bin"; f3="$b/chat/$c3/40000000-0000-4000-8000-000000000003.bin"
mkdir -p "$root/$(dirname "$f1")" "$root/$(dirname "$f2")" "$root/$(dirname "$f3")"
printf KEEP_A > "$root/$f1";printf DELETE_A > "$root/$f2";printf KEEP_B > "$root/$f3"
manifest(){ p "$1" -c "select coalesce(jsonb_agg(to_jsonb(o) order by path),'[]'::jsonb) from recovery_fixture.objects o" > "$2"; }
rows(){ p "$1" -c "select encode(sha256(convert_to(jsonb_build_object('chats',(select jsonb_agg(to_jsonb(c) order by id) from recovery_fixture.chats c),'messages',(select jsonb_agg(to_jsonb(m) order by id) from recovery_fixture.messages m),'objects',(select jsonb_agg(to_jsonb(o) order by path) from recovery_fixture.objects o))::text,'UTF8')),'hex')"; }
manifest "$src" "$tmp/manifest.json"; before="$(rows "$src")"; python3 docs/web-interop-preview/storage-recovery-verify.py verify "$root" "$tmp/manifest.json"
cp -a "$root/." "$archive/";cp -a "$archive/." "$restored/"
docker exec "$PG_CONTAINER" pg_dump -U postgres -d "$src" --format=custom --no-owner > "$tmp/db.dump"
sha256sum "$tmp/db.dump" > "$tmp/db.sha256";sha256sum -c "$tmp/db.sha256"
docker exec "$PG_CONTAINER" createdb -U postgres "$dst";docker exec -i "$PG_CONTAINER" pg_restore -U postgres -d "$dst" --no-owner --exit-on-error < "$tmp/db.dump"
[[ "$(rows "$dst")" == "$before" ]];manifest "$dst" "$tmp/restored-manifest.json";cmp -s "$tmp/manifest.json" "$tmp/restored-manifest.json"
python3 docs/web-interop-preview/storage-recovery-verify.py verify "$restored" "$tmp/restored-manifest.json"
[[ "$(p "$dst" -c "begin;set role recovery_reader;select set_config('request.jwt.claim.sub','$a',false);select count(*) from recovery_fixture.chats;rollback;" | tail -1)" == 2 ]]
# Negative bytes integrity checks are real local fixture mutations only.
printf CORRUPT > "$restored/$f1"; if python3 docs/web-interop-preview/storage-recovery-verify.py verify "$restored" "$tmp/restored-manifest.json"; then exit 1; fi
cp "$archive/$f1" "$restored/$f1";python3 docs/web-interop-preview/storage-recovery-verify.py verify "$restored" "$tmp/restored-manifest.json"
# Wrong owner, duplicate path and escape metadata, plus missing or symlinked bytes.
python3 - "$tmp/restored-manifest.json" "$tmp" <<'PY'
import json,sys,copy
from pathlib import Path
rows=json.loads(Path(sys.argv[1]).read_text());root=Path(sys.argv[2])
bad=copy.deepcopy(rows);bad[0]['user_id']='10000000-0000-4000-8000-000000000002';(root/'wrong-owner.json').write_text(json.dumps(bad))
bad=copy.deepcopy(rows);bad[0]['path']='../escape.bin';(root/'escape.json').write_text(json.dumps(bad))
(root/'duplicate.json').write_text(json.dumps(rows+[rows[0]]))
PY
for bad in wrong-owner escape duplicate; do
 if python3 docs/web-interop-preview/storage-recovery-verify.py verify "$restored" "$tmp/$bad.json";then exit 1;fi
done
mv "$restored/$f1" "$tmp/missing-bytes"
if python3 docs/web-interop-preview/storage-recovery-verify.py verify "$restored" "$tmp/restored-manifest.json";then exit 1;fi
ln -s "$tmp/missing-bytes" "$restored/$f1"
if python3 docs/web-interop-preview/storage-recovery-verify.py verify "$restored" "$tmp/restored-manifest.json";then exit 1;fi
rm -- "$restored/$f1";mv "$tmp/missing-bytes" "$restored/$f1"
python3 docs/web-interop-preview/storage-recovery-verify.py verify "$restored" "$tmp/restored-manifest.json"

# After capture, a synthetic owner deletes one chat on live source; journal highwater advances 0 -> 1.
p "$src" -c "begin;insert into recovery_fixture.deletion_journal values(1,'$a','$c2','chat-attachments','$f2');delete from recovery_fixture.chats where id='$c2' and user_id='$a';commit;"
rm -- "$root/$f2"
p "$src" -c "select jsonb_agg(to_jsonb(j) order by seq) from recovery_fixture.deletion_journal j" > "$tmp/journal.json"
echo '[]' > "$tmp/missing-journal.json";if python3 docs/web-interop-preview/storage-recovery-verify.py journal "$tmp/missing-journal.json" 0 1;then exit 1;fi
python3 docs/web-interop-preview/storage-recovery-verify.py journal "$tmp/journal.json" 0 1
# Only the exact synthetic deleted ID/path is replayed into the isolated scratch restore.
p "$dst" -c "begin;do \$f\$ begin if not exists(select 1 from recovery_fixture.objects where user_id='$a' and chat_id='$c2' and bucket='chat-attachments' and path='$f2') then raise exception 'expected deletion target missing';end if;end \$f\$;insert into recovery_fixture.deletion_journal values(1,'$a','$c2','chat-attachments','$f2');delete from recovery_fixture.chats where id='$c2' and user_id='$a';commit;"
# Exact path previously verified by manifest and journal; synthetic scratch root only.
rm -- "$restored/$f2"
manifest "$src" "$tmp/live-manifest.json";manifest "$dst" "$tmp/final-manifest.json";cmp -s "$tmp/live-manifest.json" "$tmp/final-manifest.json"
[[ "$(rows "$src")" == "$(rows "$dst")" ]];python3 docs/web-interop-preview/storage-recovery-verify.py verify "$restored" "$tmp/final-manifest.json"
[[ "$(p "$dst" -c "select count(*) from recovery_fixture.chats where id='$c2'")" == 0 ]]
[[ "$(p "$dst" -c "select count(*) from recovery_fixture.messages where content='DELETE_A'")" == 0 ]]
[[ "$(p "$dst" -c "begin;set role recovery_reader;select set_config('request.jwt.claim.sub','$a',false);select count(*) from recovery_fixture.objects;rollback;" | tail -1)" == 1 ]]
[[ "$(p "$dst" -c "begin;set role recovery_reader;select set_config('request.jwt.claim.sub','$b',false);select count(*) from recovery_fixture.objects;rollback;" | tail -1)" == 1 ]]
echo STORAGE_NATIVE_BACKUP_RESTORE_AND_DELETION_PASS
