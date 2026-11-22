#!/usr/bin/env bash
# Run an operator-requested pgBackRest backup against the backup-enabled Compose stack.
# Set DENTAL_BACKUP_S3=1 to add the separately configured remote S3 repository.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
backup_type="${1:-diff}"

case "$backup_type" in
  full|diff|incr) ;;
  *)
    printf '%s\n' 'Usage: scripts/pgbackrest_backup.sh [full|diff|incr]' >&2
    exit 2
    ;;
esac

: "${PGBACKREST_REPO1_CIPHER_PASS:?Set PGBACKREST_REPO1_CIPHER_PASS from a secret manager}"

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
  *)
    printf '%s\n' 'DENTAL_BACKUP_S3 must be 0 or 1.' >&2
    exit 2
    ;;
esac

# Ensure the custom pgBackRest image exists, then start the same Compose project/database volume.
if ! docker image inspect dental-postgres-pgbackrest:2.60.1 >/dev/null 2>&1; then
  "${compose[@]}" up --detach --build postgres
else
  "${compose[@]}" up --detach postgres
fi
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
  printf '%s\\n' 'PostgreSQL did not become ready for the scheduled backup.' >&2
  exit 1
fi

# pgBackRest defaults to repo1 for backup. Schedule each configured repository explicitly.
for repository in "${repositories[@]}"; do
  "${compose[@]}" exec -T -u postgres postgres pgbackrest --stanza=dental --repo="$repository" check
  printf 'Starting %s backup in repository %s...\n' "$backup_type" "$repository"
  "${compose[@]}" exec -T -u postgres postgres \
    pgbackrest --stanza=dental --repo="$repository" --type="$backup_type" backup
  "${compose[@]}" exec -T -u postgres postgres \
    pgbackrest --stanza=dental --repo="$repository" info
done
