#!/usr/bin/env bash
# One-time explicit initialization of an off-site Restic repository.
set -euo pipefail
umask 077

[[ "${DENTAL_RESTIC_INIT_CONFIRM:-}" == "I_UNDERSTAND" ]] || {
  printf '%s\n' 'Refusing to initialize. Set DENTAL_RESTIC_INIT_CONFIRM=I_UNDERSTAND explicitly.' >&2
  exit 2
}
: "${RESTIC_REPOSITORY:?Set RESTIC_REPOSITORY}"
: "${RESTIC_PASSWORD_FILE:?Set RESTIC_PASSWORD_FILE}"
: "${AWS_ACCESS_KEY_ID:?Set AWS_ACCESS_KEY_ID}"
: "${AWS_SECRET_ACCESS_KEY:?Set AWS_SECRET_ACCESS_KEY}"
: "${AWS_DEFAULT_REGION:?Set AWS_DEFAULT_REGION}"

python3 - "$RESTIC_REPOSITORY" <<'PY'
import re, sys
from urllib.parse import urlsplit
repository = sys.argv[1]
if not repository.startswith("s3:"):
    raise SystemExit("Restic repository must use the s3: scheme.")
parsed = urlsplit(repository[3:])
if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
    raise SystemExit("Restic S3 repository must be an HTTPS URL without embedded credentials, query or fragment.")
if parsed.hostname.lower() in {"localhost", "127.0.0.1", "::1", "0.0.0.0"}:
    raise SystemExit("Off-site Restic repository cannot use a loopback endpoint.")
parts = [part for part in parsed.path.split("/") if part]
if len(parts) < 2 or not re.fullmatch(r"[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]", parts[0]):
    raise SystemExit("Restic repository URL must include a valid S3 bucket and a non-empty prefix.")
PY
[[ -f "$RESTIC_PASSWORD_FILE" && ! -L "$RESTIC_PASSWORD_FILE" && -r "$RESTIC_PASSWORD_FILE" ]] || {
  printf '%s\n' 'RESTIC_PASSWORD_FILE must be a readable regular file, not a symlink.' >&2
  exit 2
}
password_mode="$(stat -c '%a' "$RESTIC_PASSWORD_FILE")"
if (( (8#$password_mode & 077) != 0 )); then
  printf '%s\n' 'RESTIC_PASSWORD_FILE must use mode 0600 or 0400.' >&2
  exit 2
fi
restic version | grep -F "restic 0.20.0" >/dev/null || {
  printf '%s\n' 'This initialization script requires the reviewed Restic 0.20.0 binary.' >&2
  exit 2
}
if restic cat config >/dev/null 2>&1; then
  printf '%s\n' 'Repository already exists; refusing to initialize or overwrite it.' >&2
  exit 2
fi
restic init
restic check
printf '%s\n' 'PASS: off-site Restic repository initialized and metadata-checked.'
