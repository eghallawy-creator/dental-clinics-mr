#!/usr/bin/env bash
# End-to-end pgBackRest full backup + point-in-time restore rehearsal.
# Uses an isolated Compose project, generated fake rows and disposable Docker volumes only.
set -euo pipefail
umask 077

if [[ "${DENTAL_BACKUP_DRILL_CONFIRM:-}" != "SYNTHETIC_ONLY" ]]; then
  printf '%s\n' 'Refusing to run: set DENTAL_BACKUP_DRILL_CONFIRM=SYNTHETIC_ONLY' >&2
  exit 2
fi

command -v docker >/dev/null || {
  printf '%s\n' 'Docker is required for this synthetic backup drill.' >&2
  exit 3
}
command -v python3 >/dev/null || {
  printf '%s\n' 'Python 3 is required to validate machine-readable pgBackRest metadata.' >&2
  exit 3
}

: "${DENTAL_DB_PASSWORD:?Set a synthetic DENTAL_DB_PASSWORD for the drill}"
: "${PGBACKREST_REPO1_CIPHER_PASS:?Set a synthetic pgBackRest encryption passphrase for the drill}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
project="dental-pgbackrest-drill-$(date -u +%s)-$$"
restore_volume="${project}_restore_pgdata"
restore_container="${project}-restore"
repo_volume="${project}_dental_pgbackrest"
spool_volume="${project}_dental_pgbackrest_spool"
image="dental-postgres-pgbackrest:2.60.1"
config_file="$repo_root/infra/backup/pgbackrest.conf.example"

compose=(
  docker compose
  --project-name "$project"
  -f "$repo_root/infra/compose.yaml"
  -f "$repo_root/infra/backup/compose.backup.yaml"
)

cleanup() {
  docker rm -f "$restore_container" >/dev/null 2>&1 || true
  docker volume rm -f "$restore_volume" >/dev/null 2>&1 || true
  "${compose[@]}" down --volumes --remove-orphans >/dev/null 2>&1 || true
}
trap cleanup EXIT

"${compose[@]}" up --detach --build postgres

ready=0
for _ in $(seq 1 60); do
  if "${compose[@]}" exec -T postgres pg_isready -U postgres -d dental_demo >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 2
done
if [[ "$ready" != "1" ]]; then
  "${compose[@]}" logs postgres >&2 || true
  printf '%s\n' 'PostgreSQL did not become ready for the synthetic backup drill.' >&2
  exit 1
fi

# Prove the asynchronous WAL spool is a named volume and survives container recreation.
postgres_container="$("${compose[@]}" ps -q postgres)"
mounted_spool="$(docker inspect "$postgres_container" --format '{{range .Mounts}}{{if eq .Destination "/var/spool/pgbackrest"}}{{.Name}}{{end}}{{end}}')"
[[ "$mounted_spool" == "$spool_volume" ]] || {
  printf 'Expected durable WAL spool volume %s, found %s\\n' "$spool_volume" "$mounted_spool" >&2
  exit 1
}
"${compose[@]}" exec -T -u postgres postgres touch /var/spool/pgbackrest/.dental-spool-persistence-check
"${compose[@]}" up --detach --force-recreate postgres
ready=0
for _ in $(seq 1 60); do
  if "${compose[@]}" exec -T postgres pg_isready -U dental_dev -d dental_demo >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 2
done
if [[ "$ready" != "1" ]]; then
  "${compose[@]}" logs postgres >&2 || true
  printf '%s\\n' 'PostgreSQL did not recover after the spool persistence recreation test.' >&2
  exit 1
fi
"${compose[@]}" exec -T -u postgres postgres test -f /var/spool/pgbackrest/.dental-spool-persistence-check || {
  printf '%s\\n' 'WAL spool contents did not survive PostgreSQL container recreation.' >&2
  exit 1
}
"${compose[@]}" exec -T -u postgres postgres rm -f /var/spool/pgbackrest/.dental-spool-persistence-check

# Simulate an already-initialized database volume whose initdb scripts will
# not run again. Remove the local pgBackRest role, then prove the initializer
# safely recreates it using the existing dental_dev administrator.
"${compose[@]}" exec -T -u postgres postgres bash -c \
  'PGPASSWORD="${POSTGRES_PASSWORD:?}" exec psql -h 127.0.0.1 -U dental_dev -d postgres -v ON_ERROR_STOP=1 -c "DROP ROLE postgres"'
DENTAL_BACKUP_S3=0 COMPOSE_PROJECT_NAME="$project" \
  bash "$repo_root/scripts/pgbackrest_init.sh"

"${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -v ON_ERROR_STOP=1 \
  -c "CREATE TABLE backup_drill_marker (marker text PRIMARY KEY, created_at timestamptz NOT NULL DEFAULT clock_timestamp())"

"${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -v ON_ERROR_STOP=1 \
  -c "INSERT INTO backup_drill_marker(marker) VALUES ('before-full-backup')"

"${compose[@]}" exec -T -u postgres postgres \
  pgbackrest --stanza=dental --type=full backup

"${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -v ON_ERROR_STOP=1 \
  -c "INSERT INTO backup_drill_marker(marker) VALUES ('after-full-backup')"

"${compose[@]}" exec -T -u postgres postgres \
  pgbackrest --stanza=dental --type=diff backup

"${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -v ON_ERROR_STOP=1 \
  -c "INSERT INTO backup_drill_marker(marker) VALUES ('after-diff-backup')"

"${compose[@]}" exec -T -u postgres postgres \
  pgbackrest --stanza=dental --type=incr backup

"${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -v ON_ERROR_STOP=1 \
  -c "INSERT INTO backup_drill_marker(marker) VALUES ('at-pitr-target')"

target_time="$("${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -Atqc \
  "SELECT to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') || '+00'")"

"${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -v ON_ERROR_STOP=1 \
  -c "INSERT INTO backup_drill_marker(marker) VALUES ('after-pitr-target')"

archived_before="$("${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -Atqc \
  "SELECT archived_count FROM pg_stat_archiver")"

"${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -v ON_ERROR_STOP=1 \
  -c "SELECT pg_switch_wal()"

archived=0
for _ in $(seq 1 60); do
  archived_now="$("${compose[@]}" exec -T postgres psql -U postgres -d dental_demo -Atqc \
    "SELECT archived_count FROM pg_stat_archiver")"
  if [[ "$archived_now" =~ ^[0-9]+$ ]] && (( archived_now > archived_before )); then
    archived=1
    break
  fi
  sleep 1
done
if [[ "$archived" != "1" ]]; then
  "${compose[@]}" logs postgres >&2 || true
  printf '%s\n' 'WAL was not archived after pg_switch_wal().' >&2
  exit 1
fi
archived_after="$archived_now"

"${compose[@]}" exec -T -u postgres postgres pgbackrest --stanza=dental check
backup_info="$("${compose[@]}" exec -T -u postgres postgres pgbackrest \
  --stanza=dental --output=json info)"
for backup_type in full diff incr; do
  if ! python3 -c '
import json, sys

expected = sys.argv[1]
data = json.load(sys.stdin)

def walk(value):
    if isinstance(value, dict):
        if value.get("type") in {"full", "diff", "incr"} and isinstance(value.get("label"), str):
            yield value
        for child in value.values():
            yield from walk(child)
    elif isinstance(value, list):
        for child in value:
            yield from walk(child)

matches = [backup for backup in walk(data) if backup.get("type") == expected]
assert matches, f"no {expected} backup found in nested pgBackRest JSON metadata"
' "$backup_type" <<< "$backup_info"; then
    printf 'FAIL: expected a %s backup in pgBackRest JSON metadata.\n' "$backup_type" >&2
    exit 1
  fi
done

"${compose[@]}" exec -T -u postgres postgres pgbackrest --stanza=dental verify
if "${compose[@]}" exec -T -e PGBACKREST_REPO1_CIPHER_PASS=invalid-synthetic-cipher-pass \
  -u postgres postgres pgbackrest --stanza=dental verify >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: pgBackRest accepted an incorrect local repository cipher passphrase.' >&2
  exit 1
fi

docker volume create "$restore_volume" >/dev/null
docker run --rm --user root --entrypoint bash \
  --mount "type=volume,source=$restore_volume,target=/var/lib/postgresql/data" \
  "$image" -lc 'chown postgres:postgres /var/lib/postgresql/data'

# Restore to a separate, empty PostgreSQL data volume. The source database is never stopped or overwritten.
restore_started_epoch="$(date +%s)"
docker run --rm --user postgres --entrypoint pgbackrest \
  --env "PGBACKREST_REPO1_CIPHER_PASS=$PGBACKREST_REPO1_CIPHER_PASS" \
  --mount "type=volume,source=$repo_volume,target=/var/lib/pgbackrest,readonly" \
  --mount "type=volume,source=$restore_volume,target=/var/lib/postgresql/data" \
  --mount "type=bind,source=$config_file,target=/etc/pgbackrest/pgbackrest.conf,readonly" \
  "$image" --stanza=dental --type=time --target="$target_time" --target-action=promote restore

docker run --detach --name "$restore_container" --network none \
  --env "POSTGRES_USER=dental_dev" \
  --env "POSTGRES_PASSWORD=$DENTAL_DB_PASSWORD" \
  --env "POSTGRES_DB=dental_demo" \
  --env "PGBACKREST_REPO1_CIPHER_PASS=$PGBACKREST_REPO1_CIPHER_PASS" \
  --mount "type=volume,source=$restore_volume,target=/var/lib/postgresql/data" \
  --mount "type=volume,source=$repo_volume,target=/var/lib/pgbackrest,readonly" \
  --mount "type=bind,source=$config_file,target=/etc/pgbackrest/pgbackrest.conf,readonly" \
  "$image" postgres -c archive_mode=off >/dev/null

recovered=0
for _ in $(seq 1 90); do
  in_recovery="$(docker exec "$restore_container" psql -U postgres -d dental_demo -Atqc \
    'SELECT pg_is_in_recovery()' 2>/dev/null || true)"
  if [[ "$in_recovery" == "f" ]]; then
    recovered=1
    break
  fi
  sleep 2
done
if [[ "$recovered" != "1" ]]; then
  docker logs "$restore_container" >&2 || true
  printf '%s\n' 'The isolated PostgreSQL restore did not finish recovery and promote.' >&2
  exit 1
fi
restore_rto_seconds="$(( $(date +%s) - restore_started_epoch ))"

assert_marker_count() {
  local marker="$1"
  local expected="$2"
  local actual
  actual="$(docker exec "$restore_container" psql -U postgres -d dental_demo -Atqc \
    "SELECT count(*) FROM backup_drill_marker WHERE marker = '$marker'")"
  if [[ "$actual" != "$expected" ]]; then
    printf 'FAIL: marker %s expected count %s, got %s\n' "$marker" "$expected" "$actual" >&2
    exit 1
  fi
}

assert_marker_count "before-full-backup" "1"
assert_marker_count "after-full-backup" "1"
assert_marker_count "after-diff-backup" "1"
assert_marker_count "at-pitr-target" "1"
assert_marker_count "after-pitr-target" "0"

if [[ -n "${DENTAL_BACKUP_DRILL_REPORT:-}" ]]; then
  python3 - "${DENTAL_BACKUP_DRILL_REPORT}" "$project" "$target_time" "$archived_before" "$archived_after" "$restore_rto_seconds" <<'PY'
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

report_path, project, target_time, archived_before, archived_after, restore_rto_seconds = sys.argv[1:]
report = {
    "schema_version": 1,
    "status": "passed",
    "drill": "pgbackrest-full-diff-incr-pitr",
    "generated_at_utc": datetime.now(timezone.utc).isoformat(),
    "compose_project": project,
    "backup_types_verified": ["full", "diff", "incr"],
    "wrong_cipher_passphrase_rejected": True,
    "wal_archived_before": int(archived_before),
    "wal_archived_after": int(archived_after),
    "pitr_target_utc": target_time,
    "restore_target": "separate-disposable-postgresql-volume",
    "restore_rto_seconds": int(restore_rto_seconds),
    "marker_assertions": {
        "before-full-backup": True,
        "after-full-backup": True,
        "after-diff-backup": True,
        "at-pitr-target": True,
        "after-pitr-target-excluded": True,
    },
    "synthetic_data_only": True,
}
path = Path(report_path)
path.parent.mkdir(parents=True, exist_ok=True)
with path.open("x", encoding="utf-8") as stream:
    json.dump(report, stream, indent=2, sort_keys=True)
    stream.write("\n")
PY
fi

printf '%s\n' 'PASS: encrypted pgBackRest full/diff/incr backups, WAL archive and isolated PITR restore.'
