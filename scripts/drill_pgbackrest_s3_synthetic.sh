#!/usr/bin/env bash
# End-to-end encrypted pgBackRest S3 repo2 rehearsal using SeaweedFS and synthetic rows only.
# Restores from repo2 to a separate disposable PostgreSQL volume; never touches app data.
set -euo pipefail
umask 077

if [[ "${DENTAL_BACKUP_S3_LAB_CONFIRM:-}" != "SYNTHETIC_ONLY" ]]; then
  printf '%s\n' 'Refusing to run: set DENTAL_BACKUP_S3_LAB_CONFIRM=SYNTHETIC_ONLY' >&2
  exit 2
fi
command -v docker >/dev/null || { printf '%s\n' 'Docker is required.' >&2; exit 3; }
command -v python3 >/dev/null || { printf '%s\n' 'Python 3 is required.' >&2; exit 3; }

: "${DENTAL_DB_PASSWORD:?Set a synthetic database password}"
: "${PGBACKREST_REPO1_CIPHER_PASS:?Set a synthetic local repo passphrase}"
: "${PGBACKREST_S3_BUCKET:?Set the synthetic S3 bucket}"
: "${PGBACKREST_S3_ACCESS_KEY:?Set synthetic S3 access key}"
: "${PGBACKREST_S3_SECRET_KEY:?Set synthetic S3 secret key}"
: "${PGBACKREST_S3_CIPHER_PASS:?Set the synthetic remote repository passphrase}"

if [[ "${PGBACKREST_S3_ENDPOINT:-}" != "seaweedfs" || "${PGBACKREST_S3_PORT:-}" != "8333" || "${PGBACKREST_S3_VERIFY_TLS:-}" != "n" ]]; then
  printf '%s\n' 'Only the private SeaweedFS lab endpoint is permitted by this synthetic drill.' >&2
  exit 2
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
project="dental-pgbackrest-s3-drill-$(date -u +%s)-$$"
restore_volume="${project}_restore_pgdata"
restore_container="${project}-restore"
image="dental-postgres-pgbackrest:2.60.1"
config_file="$repo_root/infra/backup/pgbackrest.conf.example"

compose=(
  docker compose
  --project-name "$project"
  --project-directory "$repo_root/infra"
  -f "$repo_root/infra/backup/compose.drill.yaml"
  -f "$repo_root/infra/backup/compose.backup.yaml"
  -f "$repo_root/infra/backup/compose.s3.yaml"
  -f "$repo_root/infra/backup/compose.s3-lab.yaml"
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
  "${compose[@]}" logs seaweedfs >&2 || true
  printf '%s\n' 'PostgreSQL/SeaweedFS did not become ready.' >&2
  exit 1
fi

# stanza-create initializes both local repo1 and remote repo2. Retry while SeaweedFS starts.
stanza_ready=0
for _ in $(seq 1 45); do
  if "${compose[@]}" exec -T -u postgres postgres pgbackrest --stanza=dental stanza-create; then
    stanza_ready=1
    break
  fi
  sleep 2
done
if [[ "$stanza_ready" != "1" ]]; then
  "${compose[@]}" logs postgres >&2 || true
  "${compose[@]}" logs seaweedfs >&2 || true
  printf '%s\n' 'pgBackRest stanza initialization did not complete.' >&2
  exit 1
fi
"${compose[@]}" exec -T -u postgres postgres pgbackrest --stanza=dental check
"${compose[@]}" exec -T -u postgres postgres pgbackrest --repo=2 --stanza=dental check

# Verify that the remote repository rejects invalid S3 credentials.
if "${compose[@]}" exec -T \
  -e PGBACKREST_REPO2_S3_KEY=invalid-synthetic-access-key \
  -e PGBACKREST_REPO2_S3_KEY_SECRET=invalid-synthetic-secret-key \
  -u postgres postgres pgbackrest --repo=2 --stanza=dental check >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: SeaweedFS accepted invalid pgBackRest S3 credentials.' >&2
  exit 1
fi

"${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -v ON_ERROR_STOP=1 \
  -c "CREATE TABLE backup_drill_marker (marker text PRIMARY KEY, created_at timestamptz NOT NULL DEFAULT clock_timestamp())"
"${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -v ON_ERROR_STOP=1 \
  -c "INSERT INTO backup_drill_marker(marker) VALUES ('before-full-backup')"

for backup_type in full diff incr; do
  case "$backup_type" in
    full) ;;
    diff) "${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -v ON_ERROR_STOP=1 -c "INSERT INTO backup_drill_marker(marker) VALUES ('after-full-backup')" ;;
    incr) "${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -v ON_ERROR_STOP=1 -c "INSERT INTO backup_drill_marker(marker) VALUES ('after-diff-backup')" ;;
  esac
  "${compose[@]}" exec -T -u postgres postgres \
    pgbackrest --repo=2 --stanza=dental --type="$backup_type" backup
done

"${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -v ON_ERROR_STOP=1 \
  -c "INSERT INTO backup_drill_marker(marker) VALUES ('at-pitr-target')"
target_time="$("${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -Atqc \
  "SELECT to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') || '+00'")"
"${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -v ON_ERROR_STOP=1 \
  -c "INSERT INTO backup_drill_marker(marker) VALUES ('after-pitr-target')"

archived_before="$("${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -Atqc \
  "SELECT archived_count FROM pg_stat_archiver")"
"${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -v ON_ERROR_STOP=1 -c "SELECT pg_switch_wal()"

archived=0
for _ in $(seq 1 60); do
  archived_now="$("${compose[@]}" exec -T postgres psql -U dental_dev -d dental_demo -Atqc \
    "SELECT archived_count FROM pg_stat_archiver")"
  if [[ "$archived_now" =~ ^[0-9]+$ ]] && (( archived_now > archived_before )); then
    archived=1
    break
  fi
  sleep 1
done
if [[ "$archived" != "1" ]]; then
  "${compose[@]}" logs postgres >&2 || true
  printf '%s\n' 'WAL was not archived.' >&2
  exit 1
fi
archived_after="$archived_now"
# Confirm repo2 can retrieve the archive, not merely that PostgreSQL queued a WAL segment.
"${compose[@]}" exec -T -u postgres postgres pgbackrest --repo=2 --stanza=dental check

backup_info="$("${compose[@]}" exec -T -u postgres postgres pgbackrest --repo=2 --stanza=dental --output=json info)"
python3 -c '
import json, sys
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
types = {item["type"] for item in walk(data)}
assert {"full", "diff", "incr"} <= types, f"missing backup types: {types}"
' <<< "$backup_info"

"${compose[@]}" exec -T -u postgres postgres pgbackrest --repo=2 --stanza=dental verify
if "${compose[@]}" exec -T \
  -e PGBACKREST_REPO2_CIPHER_PASS=invalid-synthetic-remote-cipher-pass \
  -u postgres postgres pgbackrest --repo=2 --stanza=dental verify >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: pgBackRest accepted an incorrect remote repository cipher passphrase.' >&2
  exit 1
fi

docker volume create "$restore_volume" >/dev/null
docker run --rm --user root --entrypoint bash \
  --mount "type=volume,source=$restore_volume,target=/var/lib/postgresql/data" \
  "$image" -lc 'chown postgres:postgres /var/lib/postgresql/data'

# Restore specifically from remote S3 repo2. No local backup volume is mounted.
restore_started_epoch="$(date +%s)"
docker run --rm --user postgres --network "${project}_default" --entrypoint pgbackrest \
  --env "PGBACKREST_REPO2_TYPE=s3" \
  --env "PGBACKREST_REPO2_PATH=/dental-clinics" \
  --env "PGBACKREST_REPO2_S3_BUCKET=$PGBACKREST_S3_BUCKET" \
  --env "PGBACKREST_REPO2_S3_ENDPOINT=$PGBACKREST_S3_ENDPOINT" \
  --env "PGBACKREST_REPO2_S3_REGION=${PGBACKREST_S3_REGION:-us-east-1}" \
  --env "PGBACKREST_REPO2_S3_URI_STYLE=path" \
  --env "PGBACKREST_REPO2_STORAGE_PORT=$PGBACKREST_S3_PORT" \
  --env "PGBACKREST_REPO2_STORAGE_VERIFY_TLS=$PGBACKREST_S3_VERIFY_TLS" \
  --env "PGBACKREST_REPO2_S3_KEY=$PGBACKREST_S3_ACCESS_KEY" \
  --env "PGBACKREST_REPO2_S3_KEY_SECRET=$PGBACKREST_S3_SECRET_KEY" \
  --env "PGBACKREST_REPO2_CIPHER_TYPE=aes-256-cbc" \
  --env "PGBACKREST_REPO2_CIPHER_PASS=$PGBACKREST_S3_CIPHER_PASS" \
  --mount "type=volume,source=$restore_volume,target=/var/lib/postgresql/data" \
  --mount "type=bind,source=$config_file,target=/etc/pgbackrest/pgbackrest.conf,readonly" \
  "$image" --repo=2 --stanza=dental --type=time --target="$target_time" --target-action=promote restore

docker run --detach --name "$restore_container" --network "${project}_default" \
  --env "POSTGRES_USER=dental_dev" \
  --env "POSTGRES_PASSWORD=$DENTAL_DB_PASSWORD" \
  --env "POSTGRES_DB=dental_demo" \
  --env "PGBACKREST_REPO2_TYPE=s3" \
  --env "PGBACKREST_REPO2_PATH=/dental-clinics" \
  --env "PGBACKREST_REPO2_S3_BUCKET=$PGBACKREST_S3_BUCKET" \
  --env "PGBACKREST_REPO2_S3_ENDPOINT=$PGBACKREST_S3_ENDPOINT" \
  --env "PGBACKREST_REPO2_S3_REGION=${PGBACKREST_S3_REGION:-us-east-1}" \
  --env "PGBACKREST_REPO2_S3_URI_STYLE=path" \
  --env "PGBACKREST_REPO2_STORAGE_PORT=$PGBACKREST_S3_PORT" \
  --env "PGBACKREST_REPO2_STORAGE_VERIFY_TLS=$PGBACKREST_S3_VERIFY_TLS" \
  --env "PGBACKREST_REPO2_S3_KEY=$PGBACKREST_S3_ACCESS_KEY" \
  --env "PGBACKREST_REPO2_S3_KEY_SECRET=$PGBACKREST_S3_SECRET_KEY" \
  --env "PGBACKREST_REPO2_CIPHER_TYPE=aes-256-cbc" \
  --env "PGBACKREST_REPO2_CIPHER_PASS=$PGBACKREST_S3_CIPHER_PASS" \
  --mount "type=volume,source=$restore_volume,target=/var/lib/postgresql/data" \
  --mount "type=bind,source=$config_file,target=/etc/pgbackrest/pgbackrest.conf,readonly" \
  "$image" postgres -c archive_mode=off \
    -c "restore_command=pgbackrest --repo=2 --stanza=dental archive-get %f \"%p\"" >/dev/null

recovered=0
for _ in $(seq 1 90); do
  in_recovery="$(docker exec "$restore_container" psql -U postgres -d dental_demo -Atqc \
    'SELECT pg_is_in_recovery()' 2>/dev/null || true)"
  if [[ "$in_recovery" == "f" ]]; then recovered=1; break; fi
  sleep 2
done
if [[ "$recovered" != "1" ]]; then
  docker logs "$restore_container" >&2 || true
  printf '%s\n' 'Remote PITR restore did not promote.' >&2
  exit 1
fi
restore_rto_seconds="$(( $(date +%s) - restore_started_epoch ))"

assert_marker_count() {
  local marker="$1" expected="$2" actual
  actual="$(docker exec "$restore_container" psql -U postgres -d dental_demo -Atqc \
    "SELECT count(*) FROM backup_drill_marker WHERE marker = '$marker'")"
  if [[ "$actual" != "$expected" ]]; then
    printf 'FAIL: marker %s expected %s, got %s\n' "$marker" "$expected" "$actual" >&2
    exit 1
  fi
}
assert_marker_count before-full-backup 1
assert_marker_count after-full-backup 1
assert_marker_count after-diff-backup 1
assert_marker_count at-pitr-target 1
assert_marker_count after-pitr-target 0

if [[ -n "${DENTAL_BACKUP_S3_DRILL_REPORT:-}" ]]; then
  python3 - "${DENTAL_BACKUP_S3_DRILL_REPORT}" "$project" "$target_time" "$archived_before" "$archived_after" "$restore_rto_seconds" "$PGBACKREST_S3_BUCKET" <<'PY'
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

report_path, project, target_time, archived_before, archived_after, restore_rto_seconds, bucket = sys.argv[1:]
report = {
    "schema_version": 1,
    "status": "passed",
    "drill": "pgbackrest-s3-repo2-full-diff-incr-pitr",
    "generated_at_utc": datetime.now(timezone.utc).isoformat(),
    "compose_project": project,
    "remote_repository": f"s3://{bucket}/dental-clinics",
    "backup_types_verified": ["full", "diff", "incr"],
    "wrong_cipher_passphrase_rejected": True,
    "wal_archived_before": int(archived_before),
    "wal_archived_after": int(archived_after),
    "pitr_target_utc": target_time,
    "restore_target": "separate-disposable-postgresql-volume",
    "restore_source": "repo2-only; local repository volume not mounted",
    "restore_rto_seconds": int(restore_rto_seconds),
    "invalid_s3_credentials_rejected": True,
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

printf '%s\n' 'PASS: encrypted pgBackRest repo2 S3 full/diff/incr backup, WAL archive and remote PITR restore.'
