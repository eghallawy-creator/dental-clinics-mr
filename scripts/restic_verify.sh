#!/usr/bin/env bash
# Full Restic repository data read/check. Run on a maintenance window for large repositories.
set -euo pipefail
fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }
: "${RESTIC_REPOSITORY:?Set RESTIC_REPOSITORY}"
: "${RESTIC_PASSWORD_FILE:?Set RESTIC_PASSWORD_FILE}"
case "$RESTIC_REPOSITORY" in
  s3:https://*) ;;
  *) fail "Full production verification requires an HTTPS S3 repository." ;;
esac
command -v python3 >/dev/null || fail "Python 3 is required."
python3 - "$RESTIC_REPOSITORY" <<'PY'
import sys
from urllib.parse import urlsplit
u = urlsplit(sys.argv[1][3:])
if u.scheme != "https" or not u.hostname or u.username or u.password or u.query or u.fragment or u.path in ("", "/"):
    raise SystemExit("RESTIC_REPOSITORY must be HTTPS S3 with a bucket path and no embedded credentials.")
try:
    _ = u.port
except ValueError as exc:
    raise SystemExit("RESTIC_REPOSITORY contains an invalid port.") from exc
PY
restic version | grep -F "restic 0.20.0" >/dev/null ||
  fail "The production verification unit requires Restic 0.20.0."
[[ -f "$RESTIC_PASSWORD_FILE" && ! -L "$RESTIC_PASSWORD_FILE" && -r "$RESTIC_PASSWORD_FILE" ]] ||
  fail "RESTIC_PASSWORD_FILE must be a readable regular file, not a symlink."
password_mode="$(stat -c '%a' "$RESTIC_PASSWORD_FILE")"
[[ "$password_mode" == "600" || "$password_mode" == "400" ]] ||
  fail "RESTIC_PASSWORD_FILE must have mode 0600 or 0400."
restic --repo "$RESTIC_REPOSITORY" --password-file "$RESTIC_PASSWORD_FILE" check --read-data
printf '%s\n' 'PASS: full Restic repository data verification completed.'
