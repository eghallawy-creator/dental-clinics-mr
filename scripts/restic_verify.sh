#!/usr/bin/env bash
# Full Restic repository data read/check. Run on a maintenance window for large repositories.
set -euo pipefail
: "${RESTIC_REPOSITORY:?Set RESTIC_REPOSITORY}"
: "${RESTIC_PASSWORD_FILE:?Set RESTIC_PASSWORD_FILE}"
restic version | grep -F "restic 0.20.0" >/dev/null || {
  printf '%s\\n' 'The production verification unit requires Restic 0.20.0.' >&2
  exit 2
}
[[ -f "$RESTIC_PASSWORD_FILE" && -r "$RESTIC_PASSWORD_FILE" ]] || {
  printf '%s\n' 'RESTIC_PASSWORD_FILE must be a readable regular file.' >&2
  exit 2
}
password_mode="$(stat -c '%a' "$RESTIC_PASSWORD_FILE")"
if (( (8#$password_mode & 077) != 0 )); then
  printf '%s\n' 'RESTIC_PASSWORD_FILE must not be group/world accessible (chmod 600).' >&2
  exit 2
fi
restic --repo "$RESTIC_REPOSITORY" --password-file "$RESTIC_PASSWORD_FILE" check --read-data
printf '%s\n' 'PASS: full Restic repository data verification completed.'
