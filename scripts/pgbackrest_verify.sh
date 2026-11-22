#!/usr/bin/env bash
# Verify every configured pgBackRest repository. This can be I/O intensive.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
: "${DENTAL_DB_PASSWORD:?Set DENTAL_DB_PASSWORD}"
: "${PGBACKREST_REPO1_CIPHER_PASS:?Set PGBACKREST_REPO1_CIPHER_PASS}"
(( ${#PGBACKREST_REPO1_CIPHER_PASS} >= 32 )) || { printf '%s\\n' 'Local pgBackRest cipher passphrase must be at least 32 characters.' >&2; exit 2; }

compose=(
  docker compose
  -f "$repo_root/infra/compose.yaml"
  -f "$repo_root/infra/backup/compose.backup.yaml"
)
repositories=(1)
case "${DENTAL_BACKUP_S3:-0}" in
  0) ;;
  1)
    : "${PGBACKREST_S3_BUCKET:?Set PGBACKREST_S3_BUCKET}"
    : "${PGBACKREST_S3_ENDPOINT:?Set PGBACKREST_S3_ENDPOINT}"
    : "${PGBACKREST_S3_ACCESS_KEY:?Set PGBACKREST_S3_ACCESS_KEY}"
    : "${PGBACKREST_S3_SECRET_KEY:?Set PGBACKREST_S3_SECRET_KEY}"
    : "${PGBACKREST_S3_CIPHER_PASS:?Set PGBACKREST_S3_CIPHER_PASS}"
    PGBACKREST_S3_PORT="${PGBACKREST_S3_PORT:-443}"
    PGBACKREST_S3_URI_STYLE="${PGBACKREST_S3_URI_STYLE:-path}"
    PGBACKREST_S3_VERIFY_TLS="${PGBACKREST_S3_VERIFY_TLS:-y}"
    [[ "$PGBACKREST_S3_ENDPOINT" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || { printf '%s\\n' 'S3 endpoint must be a hostname only.' >&2; exit 2; }
    [[ "$PGBACKREST_S3_ENDPOINT" != "localhost" && "$PGBACKREST_S3_ENDPOINT" != "127.0.0.1" && "$PGBACKREST_S3_ENDPOINT" != "seaweedfs" ]] || { printf '%s\\n' 'Remote S3 repository cannot use a loopback/lab endpoint.' >&2; exit 2; }
    [[ "$PGBACKREST_S3_BUCKET" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] || { printf '%s\\n' 'S3 bucket name is invalid.' >&2; exit 2; }
    [[ "$PGBACKREST_S3_PORT" =~ ^[0-9]+$ ]] && (( PGBACKREST_S3_PORT >= 1 && PGBACKREST_S3_PORT <= 65535 )) || { printf '%s\\n' 'S3 port is invalid.' >&2; exit 2; }
    [[ "$PGBACKREST_S3_VERIFY_TLS" == "y" ]] || { printf '%s\\n' 'Remote S3 backups require TLS verification.' >&2; exit 2; }
    [[ "$PGBACKREST_S3_URI_STYLE" == "path" || "$PGBACKREST_S3_URI_STYLE" == "host" ]] || { printf '%s\\n' 'S3 URI style must be path or host.' >&2; exit 2; }
    (( ${#PGBACKREST_S3_CIPHER_PASS} >= 32 )) || { printf '%s\\n' 'Remote S3 cipher passphrase must be at least 32 characters.' >&2; exit 2; }
    export PGBACKREST_S3_PORT PGBACKREST_S3_URI_STYLE PGBACKREST_S3_VERIFY_TLS
    compose+=(-f "$repo_root/infra/backup/compose.s3.yaml")
    repositories+=(2)
    ;;
  *) printf '%s\n' 'DENTAL_BACKUP_S3 must be 0 or 1.' >&2; exit 2 ;;
esac

if ! docker image inspect dental-postgres-pgbackrest:2.60.1 >/dev/null 2>&1; then
  "${compose[@]}" up --detach --build postgres
else
  "${compose[@]}" up --detach postgres
fi
ready=0
for _ in $(seq 1 60); do
  if "${compose[@]}" exec -T postgres pg_isready -U dental_dev -d dental_demo >/dev/null 2>&1; then ready=1; break; fi
  sleep 2
done
if [[ "$ready" != "1" ]]; then
  "${compose[@]}" logs postgres >&2 || true
  printf '%s\n' 'PostgreSQL did not become ready for repository verification.' >&2
  exit 1
fi

for repository in "${repositories[@]}"; do
  printf 'Verifying pgBackRest repository %s...\n' "$repository"
  "${compose[@]}" exec -T -u postgres postgres pgbackrest --repo="$repository" --stanza=dental check
  "${compose[@]}" exec -T -u postgres postgres pgbackrest --repo="$repository" --stanza=dental verify
  "${compose[@]}" exec -T -u postgres postgres pgbackrest --repo="$repository" --stanza=dental info
done
printf '%s\n' 'PASS: all configured pgBackRest repositories passed check and verify.'
