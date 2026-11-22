#!/usr/bin/env bash
# Initialize pgBackRest stanza(s) for the existing Dental PostgreSQL Compose project.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
: "${DENTAL_DB_PASSWORD:?Set DENTAL_DB_PASSWORD from a secret manager}"
: "${PGBACKREST_REPO1_CIPHER_PASS:?Set PGBACKREST_REPO1_CIPHER_PASS from a secret manager}"
(( ${#PGBACKREST_REPO1_CIPHER_PASS} >= 32 )) || { printf '%s\n' 'Local pgBackRest cipher passphrase must be at least 32 characters.' >&2; exit 2; }

compose=(
  docker compose
  -f "$repo_root/infra/compose.yaml"
  -f "$repo_root/infra/backup/compose.backup.yaml"
)

case "${DENTAL_BACKUP_S3:-0}" in
  0) ;;
  1)
    : "${PGBACKREST_S3_BUCKET:?Set PGBACKREST_S3_BUCKET}"
    : "${PGBACKREST_S3_ENDPOINT:?Set PGBACKREST_S3_ENDPOINT}"
    python3 "$repo_root/scripts/validate_offsite_s3_host.py" "$PGBACKREST_S3_ENDPOINT"
    : "${PGBACKREST_S3_ACCESS_KEY:?Set PGBACKREST_S3_ACCESS_KEY}"
    : "${PGBACKREST_S3_SECRET_KEY:?Set PGBACKREST_S3_SECRET_KEY}"
    : "${PGBACKREST_S3_CIPHER_PASS:?Set PGBACKREST_S3_CIPHER_PASS}"
    PGBACKREST_S3_PORT="${PGBACKREST_S3_PORT:-443}"
    PGBACKREST_S3_URI_STYLE="${PGBACKREST_S3_URI_STYLE:-path}"
    PGBACKREST_S3_VERIFY_TLS="${PGBACKREST_S3_VERIFY_TLS:-y}"
    [[ "$PGBACKREST_S3_BUCKET" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] || { printf '%s\n' 'S3 bucket name is invalid.' >&2; exit 2; }
    [[ "$PGBACKREST_S3_PORT" =~ ^[0-9]+$ ]] && (( PGBACKREST_S3_PORT >= 1 && PGBACKREST_S3_PORT <= 65535 )) || { printf '%s\n' 'S3 port is invalid.' >&2; exit 2; }
    [[ "$PGBACKREST_S3_VERIFY_TLS" == "y" ]] || { printf '%s\n' 'Remote S3 backups require TLS verification.' >&2; exit 2; }
    [[ "$PGBACKREST_S3_URI_STYLE" == "path" || "$PGBACKREST_S3_URI_STYLE" == "host" ]] || { printf '%s\n' 'S3 URI style must be path or host.' >&2; exit 2; }
    (( ${#PGBACKREST_S3_CIPHER_PASS} >= 32 )) || { printf '%s\n' 'Remote S3 cipher passphrase must be at least 32 characters.' >&2; exit 2; }
    export PGBACKREST_S3_PORT PGBACKREST_S3_URI_STYLE PGBACKREST_S3_VERIFY_TLS
    compose+=(-f "$repo_root/infra/backup/compose.s3.yaml")
    ;;
  *)
    printf '%s\n' 'DENTAL_BACKUP_S3 must be 0 or 1.' >&2
    exit 2
    ;;
esac

"${compose[@]}" up --detach --build postgres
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
  printf '%s\n' 'PostgreSQL did not become ready for pgBackRest initialization.' >&2
  exit 1
fi

# /docker-entrypoint-initdb.d runs only for a new data volume. Bootstrap the
# local pgBackRest DB role idempotently for both new and existing volumes.
# Read the admin password inside the container; do not put it in host argv.
"${compose[@]}" exec -T -u postgres postgres bash -c \
  'PGPASSWORD="${POSTGRES_PASSWORD:?}" exec psql -h 127.0.0.1 -U dental_dev -d postgres -v ON_ERROR_STOP=1' <<'SQL'
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'postgres') THEN
        CREATE ROLE postgres WITH SUPERUSER LOGIN PASSWORD NULL;
    ELSE
        ALTER ROLE postgres WITH SUPERUSER LOGIN PASSWORD NULL;
    END IF;
END
$$;
SQL

"${compose[@]}" exec -T -u postgres postgres pgbackrest --stanza=dental stanza-create
"${compose[@]}" exec -T -u postgres postgres pgbackrest --stanza=dental check
printf '%s\n' 'PASS: pgBackRest stanza initialized and all configured repositories checked.'
