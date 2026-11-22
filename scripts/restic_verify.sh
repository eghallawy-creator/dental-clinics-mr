#!/usr/bin/env bash
# Full Restic repository data read/check. Run on a maintenance window for large repositories.
set -euo pipefail
fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }

: "${RESTIC_REPOSITORY:?Set RESTIC_REPOSITORY}"
: "${RESTIC_PASSWORD_FILE:?Set RESTIC_PASSWORD_FILE}"
command -v python3 >/dev/null || fail "Python 3 is required."

python3 - "$RESTIC_REPOSITORY" <<'PY'
import ipaddress, re, sys
from urllib.parse import urlsplit
repository = sys.argv[1]
if not repository.startswith("s3:"):
    raise SystemExit("Restic repository must use the s3: scheme.")
parsed = urlsplit(repository[3:])
if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
    raise SystemExit("Restic S3 repository must be HTTPS without embedded credentials, query or fragment.")
if parsed.hostname.lower() == "localhost":
    raise SystemExit("Off-site Restic verification cannot use a loopback endpoint.")
try:
    address = ipaddress.ip_address(parsed.hostname)
    if address.is_loopback or address.is_unspecified:
        raise SystemExit("Off-site Restic verification cannot use a loopback endpoint.")
except ValueError:
    pass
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

# The systemd production environment supplies a dedicated S3 identity; ignore endpoint/profile overrides.
unset AWS_PROFILE AWS_DEFAULT_PROFILE AWS_SHARED_CREDENTIALS_FILE AWS_CONFIG_FILE \
  AWS_ENDPOINT_URL AWS_ENDPOINT_URL_S3 AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN \
  AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_CREDENTIALS_FULL_URI || true
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/restic}"
[[ "$RESTIC_CACHE_DIR" == /* && ! -L "$RESTIC_CACHE_DIR" ]] ||
  fail "RESTIC_CACHE_DIR must be an absolute non-symlink path."
mkdir -p "$RESTIC_CACHE_DIR"
[[ -d "$RESTIC_CACHE_DIR" && ! -L "$RESTIC_CACHE_DIR" ]] ||
  fail "RESTIC_CACHE_DIR must resolve to a real directory."
chmod 700 "$RESTIC_CACHE_DIR"
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RESTIC_CACHE_DIR

restic --repo "$RESTIC_REPOSITORY" --password-file "$RESTIC_PASSWORD_FILE" check --read-data
printf '%s\n' 'PASS: full Restic repository data verification completed.'
