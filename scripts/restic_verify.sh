#!/usr/bin/env bash
# Full Restic repository data read/check. Run on a maintenance window for large repositories.
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }

: "${RESTIC_REPOSITORY:?Set RESTIC_REPOSITORY}"
: "${RESTIC_PASSWORD_FILE:?Set RESTIC_PASSWORD_FILE}"
: "${AWS_ACCESS_KEY_ID:?Set AWS_ACCESS_KEY_ID}"
: "${AWS_SECRET_ACCESS_KEY:?Set AWS_SECRET_ACCESS_KEY}"
: "${AWS_DEFAULT_REGION:?Set AWS_DEFAULT_REGION}"
command -v python3 >/dev/null || fail "Python 3 is required."

python3 - "$RESTIC_REPOSITORY" "$SCRIPT_DIR/validate_offsite_s3_host.py" <<'PY'
import re, sys
from pathlib import Path
from urllib.parse import urlsplit
sys.path.insert(0, str(Path(sys.argv[2]).resolve().parent))
from validate_offsite_s3_host import validate_host

repository = sys.argv[1]
if not repository.startswith("s3:"):
    raise SystemExit("Restic repository must use the s3: scheme.")
parsed = urlsplit(repository[3:])
if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
    raise SystemExit("Restic S3 repository must be HTTPS without embedded credentials, query or fragment.")
validate_host(parsed.hostname)
try:
    _ = parsed.port
except ValueError as exc:
    raise SystemExit("RESTIC_REPOSITORY contains an invalid port.") from exc
parts = [part for part in parsed.path.split("/") if part]
if len(parts) < 2 or not re.fullmatch(r"[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]", parts[0]):
    raise SystemExit("Restic repository URL must include a valid bucket and non-empty prefix.")
PY

restic version | grep -F "restic 0.20.0" >/dev/null ||
  fail "The production verification unit requires Restic 0.20.0."
[[ -f "$RESTIC_PASSWORD_FILE" && ! -L "$RESTIC_PASSWORD_FILE" && -r "$RESTIC_PASSWORD_FILE" ]] ||
  fail "RESTIC_PASSWORD_FILE must be a readable regular file, not a symlink."
password_mode="$(stat -c '%a' "$RESTIC_PASSWORD_FILE")"
[[ "$password_mode" == "600" || "$password_mode" == "400" ]] ||
  fail "RESTIC_PASSWORD_FILE must have mode 0600 or 0400."

# Use only the explicit S3 identity; never fall back to host/container metadata roles.
unset AWS_PROFILE AWS_DEFAULT_PROFILE AWS_SHARED_CREDENTIALS_FILE AWS_CONFIG_FILE \
  AWS_ENDPOINT_URL AWS_ENDPOINT_URL_S3 AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN \
  AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_SESSION_TOKEN || true
export AWS_EC2_METADATA_DISABLED=true
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-/var/cache/restic}"
[[ "$RESTIC_CACHE_DIR" == /* && ! -L "$RESTIC_CACHE_DIR" ]] ||
  fail "RESTIC_CACHE_DIR must be an absolute non-symlink path."
mkdir -p "$RESTIC_CACHE_DIR"
[[ -d "$RESTIC_CACHE_DIR" && ! -L "$RESTIC_CACHE_DIR" ]] ||
  fail "RESTIC_CACHE_DIR must resolve to a real directory."
chmod 700 "$RESTIC_CACHE_DIR"
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RESTIC_CACHE_DIR
RESTIC_S3_BUCKET_LOOKUP="${RESTIC_S3_BUCKET_LOOKUP:-auto}"
case "$RESTIC_S3_BUCKET_LOOKUP" in
  auto|dns|path) ;;
  *) fail "RESTIC_S3_BUCKET_LOOKUP must be auto, dns or path." ;;
esac
restic_cmd=(restic --repo "$RESTIC_REPOSITORY" --password-file "$RESTIC_PASSWORD_FILE" \
  -o "s3.region=$AWS_DEFAULT_REGION" -o "s3.bucket-lookup=$RESTIC_S3_BUCKET_LOOKUP")

"${restic_cmd[@]}" check --read-data
printf '%s\n' 'PASS: full Restic repository data verification completed.'
