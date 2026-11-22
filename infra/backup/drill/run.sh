#!/usr/bin/env bash
# Real pgBackRest physical backup + Restic file backup, FAKE records only.
set -euo pipefail
umask 077
[[ "${DENTAL_BACKUP_DRILL_CONFIRM:-}" == SYNTHETIC_ONLY ]] || exit 2
for tool in pg_ctl initdb psql pgbackrest restic python3; do
  command -v "$tool" >/dev/null || { printf 'Required tool missing: %s\n' "$tool" >&2; exit 3; }
done
pgbackrest version | grep -Fx 'pgBackRest 2.60.1' >/dev/null
restic version | grep -F 'restic 0.20.0 ' >/dev/null
pg_ctl --version | grep -F ' 17.' >/dev/null
work="$(mktemp -d /tmp/dental-backup-drill.XXXXXXXX)"
cleanup() {
  for target in "$work/pg-restore" "$work/pg-source"; do
    if [[ -f "$target/postmaster.pid" ]]; then
      pg_ctl -D "$target" -m immediate stop >/dev/null 2>&1 || true
    fi
  done
  rm -rf -- "$work"
}
trap cleanup EXIT
mkdir -p "$work/socket" "$work/files/objects" "$work/restore" "$work/pgbackrest"
python3 - "$work" <<'PY'
from pathlib import Path
import secrets, sys
root = Path(sys.argv[1])
(root / 'restic-password').write_text(secrets.token_urlsafe(48))
(root / 'pgbackrest-password').write_text(secrets.token_urlsafe(48))
(root / 'files/objects/fixture.bin').write_bytes(b'SYNTHETIC NO PATIENT DATA\n' * 1024)
PY
initdb -D "$work/pg-source" --auth-local=trust --auth-host=reject >/dev/null
cat > "$work/pgbackrest.conf" <<EOF
[global]
repo1-path=$work/pgbackrest
repo1-cipher-type=aes-256-cbc
repo1-cipher-pass=$(cat "$work/pgbackrest-password")
repo1-retention-full=2
log-path=$work
lock-path=$work
spool-path=$work
log-level-console=warn
start-fast=y

[dental]
pg1-path=$work/pg-source
pg1-socket-path=$work/socket
pg1-port=55431
EOF
cat >> "$work/pg-source/postgresql.conf" <<EOF
listen_addresses = ''
port = 55431
unix_socket_directories = '$work/socket'
archive_mode = on
archive_command = 'pgbackrest --config=$work/pgbackrest.conf --stanza=dental archive-push %p'
EOF
pg_ctl -D "$work/pg-source" -l "$work/source.log" -w start >/dev/null
pg_source() { psql -X --set ON_ERROR_STOP=1 -h "$work/socket" -p 55431 "$@"; }
pg_source -d postgres -c 'CREATE DATABASE synthetic_backup_drill' >/dev/null
hash="$(sha256sum "$work/files/objects/fixture.bin" | cut -d ' ' -f 1)"
pg_source -d synthetic_backup_drill --set fixture_hash="$hash" <<'SQL' >/dev/null
CREATE TABLE attachments (id uuid PRIMARY KEY, clinic_id uuid NOT NULL,
  object_key text NOT NULL, sha256 text NOT NULL);
INSERT INTO attachments VALUES ('10000000-0000-0000-0000-000000000001',
  '20000000-0000-0000-0000-000000000001', 'objects/fixture.bin', :'fixture_hash');
SQL
pgbackrest --config="$work/pgbackrest.conf" --stanza=dental stanza-create
pgbackrest --config="$work/pgbackrest.conf" --stanza=dental check
# There is no concurrent writer in this disposable fixture. In production, all
# DB/file writes must be drained and fenced throughout BOTH backup operations.
pgbackrest --config="$work/pgbackrest.conf" --stanza=dental --type=full backup
pgbackrest --config="$work/pgbackrest.conf" --stanza=dental --output=json info > "$work/info.json"
python3 - "$work" <<'PY'
from pathlib import Path
import hashlib, json, sys
root = Path(sys.argv[1])
info = json.loads((root / 'info.json').read_text())
label = info[0]['backup'][-1]['label']
manifest = {
    'version': 1, 'syntheticOnly': True, 'stanza': 'dental',
    'pgBackRestLabel': label, 'consistency': 'all-writers-stopped',
    'objects': {'objects/fixture.bin': hashlib.sha256((root / 'files/objects/fixture.bin').read_bytes()).hexdigest()},
}
(root / 'files/backup-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
PY
restic_local() {
  env -u RESTIC_REPOSITORY -u RESTIC_PASSWORD -u RESTIC_PASSWORD_FILE \
    restic --repo "$work/restic" --password-file "$work/restic-password" "$@"
}
restic_local init >/dev/null
# Relative paths make the restored manifest portable across isolated hosts.
(cd "$work/files" && restic_local backup . --json --tag dental-consistent-synthetic) > "$work/restic-result.jsonl"
snapshot="$(python3 - "$work/restic-result.jsonl" <<'PY'
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1])]
print(next(row['snapshot_id'] for row in rows if row.get('message_type') == 'summary'))
PY
)"
[[ -n "$snapshot" ]]
restic_local check --read-data >/dev/null
restic_local restore "$snapshot" --target "$work/restore" >/dev/null
label="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["pgBackRestLabel"])' "$work/restore/backup-manifest.json")"
# Exact label, never "latest": the manifest binds the object snapshot to DB backup.
pgbackrest --config="$work/pgbackrest.conf" --stanza=dental --set="$label" \
  --pg1-path="$work/pg-restore" --type=immediate --archive-mode=off restore
# Restore the archived backup recovery settings, but isolate the new server.
pg_ctl -D "$work/pg-restore" -l "$work/restore.log" \
  -o "-p 55432 -k $work/socket -c listen_addresses='' -c archive_mode=off" -w start >/dev/null
psql -X --set ON_ERROR_STOP=1 -h "$work/socket" -p 55432 -d synthetic_backup_drill \
  --no-align --tuples-only -c "SELECT object_key || '|' || sha256 FROM attachments ORDER BY id" \
  > "$work/restored-rows.txt"
python3 - "$work" "$snapshot" <<'PY'
from pathlib import Path
import hashlib, json, sys
root = Path(sys.argv[1])
manifest = json.loads((root / 'restore/backup-manifest.json').read_text())
rows = [line.split('|') for line in (root / 'restored-rows.txt').read_text().splitlines()]
assert len(rows) == 1, 'restored PostgreSQL row count mismatch'
assert dict(rows) == manifest['objects'], 'database/object manifest mismatch'
for key, digest in rows:
    assert hashlib.sha256((root / 'restore' / key).read_bytes()).hexdigest() == digest, 'restored object corruption'
print(json.dumps({'result': 'PASS', 'syntheticOnly': True,
    'checks': ['encrypted-pgbackrest-full', 'wal-archive-check', 'encrypted-restic',
               'restic-read-data', 'exact-snapshot-restore', 'isolated-postgresql-restore',
               'database-object-hash-consistency'],
    'pgBackRestLabel': manifest['pgBackRestLabel'], 'resticSnapshot': sys.argv[2]}))
PY
