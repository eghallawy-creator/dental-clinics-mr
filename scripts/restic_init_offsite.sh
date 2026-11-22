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
command -v python3 >/dev/null || { printf '%s\n' 'Python 3 is required.' >&2; exit 3; }

python3 - "$RESTIC_REPOSITORY" <<'PY'
import ipaddress, re, sys
from urllib.parse import urlsplit
repository = sys.argv[1]
if not repository.startswith("s3:"):
    raise SystemExit("Restic repository must use the s3: scheme.")
parsed = urlsplit(repository[3:])
if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
    raise SystemExit("Restic S3 repository must be an HTTPS URL without embedded credentials, query or fragment.")
if parsed.hostname.lower() == "localhost":
    raise SystemExit("Off-site Restic repository cannot use a loopback endpoint.")
try:
    address = ipaddress.ip_address(parsed.hostname)
    if address.is_loopback or address.is_unspecified:
        raise SystemExit("Off-site Restic repository cannot use a loopback endpoint.")
except ValueError:
    pass
try:
    _ = parsed.port
except ValueError as error:
    raise SystemExit("RESTIC_REPOSITORY contains an invalid port.") from error
parts = [part for part in parsed.path.split("/") if part]
if len(parts) < 2 or not re.fullmatch(r"[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]", parts[0]):
    raise SystemExit("Restic repository URL must include a valid S3 bucket and a non-empty prefix.")
PY
[[ -f "$RESTIC_PASSWORD_FILE" && ! -L "$RESTIC_PASSWORD_FILE" && -r "$RESTIC_PASSWORD_FILE" ]] || {
  printf '%s\n' 'RESTIC_PASSWORD_FILE must be a readable regular file, not a symlink.' >&2
  exit 2
}
password_mode="$(stat -c '%a' "$RESTIC_PASSWORD_FILE")"
[[ "$password_mode" == "600" || "$password_mode" == "400" ]] || {
  printf '%s\n' 'RESTIC_PASSWORD_FILE must use mode 0600 or 0400.' >&2
  exit 2
}
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE
unset AWS_PROFILE AWS_DEFAULT_PROFILE AWS_SHARED_CREDENTIALS_FILE AWS_CONFIG_FILE \
  AWS_ENDPOINT_URL AWS_ENDPOINT_URL_S3 AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN \
  AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_CREDENTIALS_FULL_URI || true
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-/var/cache/restic}"
[[ "$RESTIC_CACHE_DIR" == /* && ! -L "$RESTIC_CACHE_DIR" ]] || {
  printf '%s\n' 'RESTIC_CACHE_DIR must be an absolute non-symlink path.' >&2
  exit 2
}
mkdir -p "$RESTIC_CACHE_DIR"
[[ -d "$RESTIC_CACHE_DIR" && ! -L "$RESTIC_CACHE_DIR" ]] || {
  printf '%s\n' 'RESTIC_CACHE_DIR must resolve to a real directory.' >&2
  exit 2
}
chmod 700 "$RESTIC_CACHE_DIR"
export RESTIC_CACHE_DIR
# Use only the explicit backup identity; do not inherit a developer profile or endpoint override.
unset AWS_PROFILE AWS_DEFAULT_PROFILE AWS_SHARED_CREDENTIALS_FILE AWS_CONFIG_FILE \
  AWS_ENDPOINT_URL AWS_ENDPOINT_URL_S3 AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN \
  AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_SESSION_TOKEN || true
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-/var/cache/restic}"
[[ "$RESTIC_CACHE_DIR" == /* && ! -L "$RESTIC_CACHE_DIR" ]] || {
  printf '%s\n' 'RESTIC_CACHE_DIR must be an absolute non-symlink path.' >&2
  exit 2
}
export RESTIC_CACHE_DIR
mkdir -p "$RESTIC_CACHE_DIR"
[[ -d "$RESTIC_CACHE_DIR" && ! -L "$RESTIC_CACHE_DIR" ]] || {
  printf '%s\n' 'RESTIC_CACHE_DIR must resolve to a real directory.' >&2
  exit 2
}
chmod 700 "$RESTIC_CACHE_DIR"

restic version | grep -F "restic 0.20.0" >/dev/null || {
  printf '%s\n' 'This initialization script requires the reviewed Restic 0.20.0 binary.' >&2
  exit 2
}
if restic cat config >/dev/null 2>&1; then
  printf '%s\n' 'Repository already exists; refusing to initialize or overwrite it.' >&2
  exit 2
fi
restic init
restic check --read-data
printf '%s\n' 'PASS: off-site Restic repository initialized and metadata-checked.'
