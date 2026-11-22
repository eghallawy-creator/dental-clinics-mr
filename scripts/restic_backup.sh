#!/usr/bin/env bash
# Optional allow-listed host-path backup for non-medical paths.
# Medical objects must use restic_backup_offsite.sh so the completed-export manifest
# and per-object hashes are validated before Restic runs.
# Never backs up PostgreSQL's live data directory or Docker volumes.
set -euo pipefail
umask 077
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }

: "${RESTIC_REPOSITORY:?Set RESTIC_REPOSITORY to an off-site S3 repository}"
: "${RESTIC_PASSWORD_FILE:?Set RESTIC_PASSWORD_FILE to a mounted secret file}"
: "${RESTIC_SOURCE_PATHS_FILE:?Set RESTIC_SOURCE_PATHS_FILE to the approved source-path list}"
: "${AWS_ACCESS_KEY_ID:?Set AWS_ACCESS_KEY_ID to the dedicated off-site backup identity}"
: "${AWS_SECRET_ACCESS_KEY:?Set AWS_SECRET_ACCESS_KEY to the dedicated off-site backup identity}"
: "${AWS_DEFAULT_REGION:?Set AWS_DEFAULT_REGION for the S3-compatible provider}"
command -v restic >/dev/null || fail "Restic binary is not installed."
command -v realpath >/dev/null || fail "realpath is required."
command -v python3 >/dev/null || fail "Python 3 is required for repository URL validation."

python3 - "$RESTIC_REPOSITORY" "$SCRIPT_DIR/validate_offsite_s3_host.py" <<'PY'
import re, sys
from pathlib import Path
from urllib.parse import urlsplit
sys.path.insert(0, str(Path(sys.argv[2]).resolve().parent))
from validate_offsite_s3_host import validate_host

repository = sys.argv[1]
if not repository.startswith("s3:"):
    raise SystemExit("Scheduled Restic backups require an s3: repository.")
parsed = urlsplit(repository[3:])
if (parsed.scheme != "https" or not parsed.hostname or parsed.username or
        parsed.password or parsed.query or parsed.fragment):
    raise SystemExit("RESTIC_REPOSITORY must be HTTPS S3 without embedded credentials, query or fragment.")
validate_host(parsed.hostname)
try:
    _ = parsed.port
except ValueError as error:
    raise SystemExit("RESTIC_REPOSITORY contains an invalid port.") from error
parts = [part for part in parsed.path.split("/") if part]
if len(parts) < 2 or not re.fullmatch(r"[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]", parts[0]):
    raise SystemExit("RESTIC_REPOSITORY must include a valid S3 bucket and non-empty prefix.")
PY

restic version | grep -F "restic 0.20.0" >/dev/null ||
  fail "The scheduled service requires the reviewed Restic 0.20.0 binary."

[[ -f "$RESTIC_PASSWORD_FILE" && ! -L "$RESTIC_PASSWORD_FILE" && -r "$RESTIC_PASSWORD_FILE" ]] ||
  fail "RESTIC_PASSWORD_FILE must be a readable regular file, not a symlink."
password_mode="$(stat -c '%a' "$RESTIC_PASSWORD_FILE")"
[[ "$password_mode" == "600" || "$password_mode" == "400" ]] ||
  fail "RESTIC_PASSWORD_FILE must have mode 0600 or 0400."

[[ -f "$RESTIC_SOURCE_PATHS_FILE" && ! -L "$RESTIC_SOURCE_PATHS_FILE" && -r "$RESTIC_SOURCE_PATHS_FILE" ]] ||
  fail "RESTIC_SOURCE_PATHS_FILE must be a readable regular file, not a symlink."
paths_mode="$(stat -c '%a' "$RESTIC_SOURCE_PATHS_FILE")"
[[ "$paths_mode" == "600" || "$paths_mode" == "400" ]] ||
  fail "RESTIC_SOURCE_PATHS_FILE must have mode 0600 or 0400."

read_subset="${RESTIC_READ_DATA_SUBSET:-5%}"
[[ "$read_subset" =~ ^([1-9]|[1-9][0-9]|100)%$ ]] ||
  fail "RESTIC_READ_DATA_SUBSET must be a percentage from 1% to 100%."

paths=()
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line#"${line%%[![:space:]]*}"}"
  [[ -z "$line" || "$line" == \#* ]] && continue
  line="${line%"${line##*[![:space:]]}"}"
  [[ "$line" == /* && "$line" != "/" ]] ||
    fail "The Restic source list contains a non-absolute or root path."
  case "$line" in
    /var/lib/postgresql|/var/lib/postgresql/*|/var/lib/pgbackrest|/var/lib/pgbackrest/*|/var/lib/docker|/var/lib/docker/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*)
      fail "A configured Restic source names a protected system/database path."
      ;;
  esac
  resolved="$(realpath -e -- "$line")" ||
    fail "A configured Restic source path does not exist."
  case "$resolved" in
    /var/lib/postgresql|/var/lib/postgresql/*|/var/lib/pgbackrest|/var/lib/pgbackrest/*|/var/lib/docker|/var/lib/docker/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*)
      fail "A configured Restic source resolves to a protected system/database path."
      ;;
  esac
  paths+=("$resolved")
done < "$RESTIC_SOURCE_PATHS_FILE"

(( ${#paths[@]} > 0 )) || fail "No approved backup source paths were configured."

RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-/var/cache/restic}"
[[ "$RESTIC_CACHE_DIR" == /* && ! -L "$RESTIC_CACHE_DIR" ]] || fail "RESTIC_CACHE_DIR must be an absolute non-symlink path."
mkdir -p "$RESTIC_CACHE_DIR"
[[ -d "$RESTIC_CACHE_DIR" && ! -L "$RESTIC_CACHE_DIR" ]] || fail "RESTIC_CACHE_DIR must resolve to a real directory."
chmod 700 "$RESTIC_CACHE_DIR"
export RESTIC_CACHE_DIR

# Use only the explicit backup identity; never fall back to ambient profiles/endpoints/metadata roles.
unset AWS_PROFILE AWS_DEFAULT_PROFILE AWS_SHARED_CREDENTIALS_FILE AWS_CONFIG_FILE \
  AWS_ENDPOINT_URL AWS_ENDPOINT_URL_S3 AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN \
  AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_SESSION_TOKEN || true
export AWS_EC2_METADATA_DISABLED=true
export RESTIC_PASSWORD_FILE RESTIC_REPOSITORY
RESTIC_S3_BUCKET_LOOKUP="${RESTIC_S3_BUCKET_LOOKUP:-auto}"
case "$RESTIC_S3_BUCKET_LOOKUP" in
  auto|dns|path) ;;
  *) fail "RESTIC_S3_BUCKET_LOOKUP must be auto, dns or path." ;;
esac
restic_cmd=(restic --repo "$RESTIC_REPOSITORY" --password-file "$RESTIC_PASSWORD_FILE" \
  -o "s3.region=$AWS_DEFAULT_REGION" -o "s3.bucket-lookup=$RESTIC_S3_BUCKET_LOOKUP")

"${restic_cmd[@]}" backup --quiet --one-file-system --host "$(hostname -f 2>/dev/null || hostname)" \
  --tag dental-clinic-files "${paths[@]}"

"${restic_cmd[@]}" check --read-data-subset="$read_subset"

printf 'PASS: off-site Restic backup and %s repository data check completed.\n' "$read_subset"
