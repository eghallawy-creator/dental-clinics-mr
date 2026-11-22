#!/usr/bin/env bash
# Run an operator-requested pgBackRest backup against the backup-enabled Compose stack.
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

if [[ -z "${PGBACKREST_REPO1_CIPHER_PASS:-}" ]]; then
  printf '%s\n' 'Set PGBACKREST_REPO1_CIPHER_PASS through your secret manager or shell environment.' >&2
  exit 2
fi

compose=(
  docker compose
  -f "$repo_root/infra/compose.yaml"
  -f "$repo_root/infra/backup/compose.backup.yaml"
)

"${compose[@]}" exec -T -u postgres postgres \
  pgbackrest --stanza=dental --type="$backup_type" backup

"${compose[@]}" exec -T -u postgres postgres \
  pgbackrest --stanza=dental info
