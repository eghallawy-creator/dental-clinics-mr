#!/usr/bin/env bash
# Verify every configured pgBackRest repository. This can be I/O intensive.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
: "${DENTAL_DB_PASSWORD:?Set DENTAL_DB_PASSWORD}"
: "${PGBACKREST_REPO1_CIPHER_PASS:?Set PGBACKREST_REPO1_CIPHER_PASS}"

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
