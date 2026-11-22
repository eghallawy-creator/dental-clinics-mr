#!/usr/bin/env bash
# Destructive restore operations are confined to a fresh disposable container.
set -euo pipefail
if [[ "${DENTAL_BACKUP_DRILL_CONFIRM:-}" != SYNTHETIC_ONLY ]]; then
  printf '%s\n' 'Set DENTAL_BACKUP_DRILL_CONFIRM=SYNTHETIC_ONLY to run the disposable drill.' >&2
  exit 2
fi
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "${DENTAL_BACKUP_DRILL_RUNTIME:-docker}" == native ]]; then
  # Starts only new temporary clusters on dedicated ports; never connects to the app database.
  exec bash "$root/infra/backup/drill/run.sh"
fi
[[ "${DENTAL_BACKUP_DRILL_RUNTIME:-docker}" == docker ]] || exit 2
command -v docker >/dev/null
docker build --file "$root/infra/backup/drill/Dockerfile" \
  --tag dental-consistent-backup-drill "$root"
# Do not accept caller-supplied mounts, repository locations, or credentials.
docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges \
  --env DENTAL_BACKUP_DRILL_CONFIRM=SYNTHETIC_ONLY \
  dental-consistent-backup-drill
