#!/usr/bin/env bash
# Off-site Restic backup of a completed medical-object export.
# Never point this script at a live PostgreSQL data directory.
set -euo pipefail
umask 077
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }

: "${RESTIC_REPOSITORY:?Set RESTIC_REPOSITORY to an off-site S3 repository}"
: "${RESTIC_PASSWORD_FILE:?Set RESTIC_PASSWORD_FILE to a mounted secret file}"
: "${DENTAL_BACKUP_SOURCE_DIR:?Set DENTAL_BACKUP_SOURCE_DIR to a completed object export}"
: "${AWS_ACCESS_KEY_ID:?Set an S3 backup identity}"
: "${AWS_SECRET_ACCESS_KEY:?Set an S3 backup identity}"
: "${AWS_DEFAULT_REGION:?Set AWS_DEFAULT_REGION}"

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
    raise SystemExit("Restic S3 repository must be an HTTPS URL without embedded credentials, query or fragment.")
validate_host(parsed.hostname)
try:
    _ = parsed.port
except ValueError as error:
    raise SystemExit("RESTIC_REPOSITORY contains an invalid port.") from error
parts = [part for part in parsed.path.split("/") if part]
if len(parts) < 2 or not re.fullmatch(r"[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]", parts[0]):
    raise SystemExit("Restic repository URL must include a valid S3 bucket and a non-empty prefix.")
PY

[[ -f "$RESTIC_PASSWORD_FILE" && ! -L "$RESTIC_PASSWORD_FILE" && -r "$RESTIC_PASSWORD_FILE" ]] ||
  fail "RESTIC_PASSWORD_FILE must be a readable regular file, not a symlink."
password_mode="$(stat -c '%a' "$RESTIC_PASSWORD_FILE")"
[[ "$password_mode" == "600" || "$password_mode" == "400" ]] ||
  fail "RESTIC_PASSWORD_FILE must have mode 0600 or 0400."

restic version | grep -F "restic 0.20.0" >/dev/null ||
  fail "This production wrapper requires the reviewed Restic 0.20.0 binary."

[[ "$DENTAL_BACKUP_SOURCE_DIR" == /* && -d "$DENTAL_BACKUP_SOURCE_DIR" && ! -L "$DENTAL_BACKUP_SOURCE_DIR" ]] ||
  fail "Backup source must be an absolute, existing, non-symlink directory."
source_dir="$(realpath -e -- "$DENTAL_BACKUP_SOURCE_DIR")"
[[ -d "$source_dir" && "$source_dir" != "/" ]] ||
  fail "Backup source must be an existing non-root directory."
case "$source_dir" in
  /var/lib/postgresql|/var/lib/postgresql/*|/var/lib/pgbackrest|/var/lib/pgbackrest/*|/var/lib/docker|/var/lib/docker/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*)
    fail "Do not back up live database or Docker volume directories with Restic; use pgBackRest for PostgreSQL."
    ;;
esac
find "$source_dir" -xdev -mindepth 1 -type f -print -quit | grep -q . ||
  fail "Backup source contains no regular files."

DENTAL_BACKUP_SOURCE_KIND="${DENTAL_BACKUP_SOURCE_KIND:-medical-export}"
case "$DENTAL_BACKUP_SOURCE_KIND" in
  medical-export)
    : "${DENTAL_MEDICAL_SOURCE_BUCKET:?Set DENTAL_MEDICAL_SOURCE_BUCKET to the configured medical S3 bucket}"
    python3 "$SCRIPT_DIR/validate_restic_source.py" --kind medical-export \
      --expected-bucket "$DENTAL_MEDICAL_SOURCE_BUCKET" "$source_dir" ||
      fail "Medical export manifest or staged data did not pass validation."
    ;;
  openbao-snapshot)
    python3 "$SCRIPT_DIR/validate_restic_source.py" --kind openbao-snapshot "$source_dir" ||
      fail "OpenBao snapshot manifest or staged data did not pass validation."
    ;;
  *)
    fail "DENTAL_BACKUP_SOURCE_KIND must be medical-export or openbao-snapshot."
    ;;
esac

export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE
RESTIC_TAG="${RESTIC_TAG:-dental-medical-files}"
[[ "$RESTIC_TAG" =~ ^[a-z0-9][a-z0-9-]{0,63}$ ]] ||
  fail "RESTIC_TAG must be a lowercase tag of 1 to 64 letters, digits or hyphens."
export RESTIC_TAG
RESTIC_HOST="${RESTIC_HOST:-$(hostname -f 2>/dev/null || hostname)}"
[[ "$RESTIC_HOST" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] ||
  fail "RESTIC_HOST must be a short hostname label."
RESTIC_KEEP_DAILY="${RESTIC_KEEP_DAILY:-7}"
RESTIC_KEEP_WEEKLY="${RESTIC_KEEP_WEEKLY:-4}"
RESTIC_KEEP_MONTHLY="${RESTIC_KEEP_MONTHLY:-12}"
RESTIC_PRUNE_ENABLED="${RESTIC_PRUNE_ENABLED:-0}"
[[ "$RESTIC_PRUNE_ENABLED" == "0" || "$RESTIC_PRUNE_ENABLED" == "1" ]] || fail "RESTIC_PRUNE_ENABLED must be 0 or 1."
for retention in "$RESTIC_KEEP_DAILY" "$RESTIC_KEEP_WEEKLY" "$RESTIC_KEEP_MONTHLY"; do
  [[ "$retention" =~ ^[1-9][0-9]{0,2}$ ]] || fail "Restic retention values must be integers from 1 to 999."
done
export RESTIC_HOST RESTIC_KEEP_DAILY RESTIC_KEEP_WEEKLY RESTIC_KEEP_MONTHLY
# Use only the explicit S3 credentials/region; ignore ambient profiles/endpoints.
unset AWS_PROFILE AWS_DEFAULT_PROFILE AWS_SHARED_CREDENTIALS_FILE AWS_CONFIG_FILE \
  AWS_ENDPOINT_URL AWS_ENDPOINT_URL_S3 AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN \
  AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_SESSION_TOKEN || true
export AWS_EC2_METADATA_DISABLED=true
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-/var/cache/restic}"
[[ "$RESTIC_CACHE_DIR" == /* && ! -L "$RESTIC_CACHE_DIR" ]] ||
  fail "RESTIC_CACHE_DIR must be an absolute non-symlink path."
export RESTIC_CACHE_DIR
mkdir -p "$RESTIC_CACHE_DIR"
[[ -d "$RESTIC_CACHE_DIR" && ! -L "$RESTIC_CACHE_DIR" ]] ||
  fail "RESTIC_CACHE_DIR must resolve to a real directory."
chmod 700 "$RESTIC_CACHE_DIR"

RESTIC_S3_BUCKET_LOOKUP="${RESTIC_S3_BUCKET_LOOKUP:-auto}"
case "$RESTIC_S3_BUCKET_LOOKUP" in
  auto|dns|path) ;;
  *) fail "RESTIC_S3_BUCKET_LOOKUP must be auto, dns or path." ;;
esac
restic_cmd=(restic -o "s3.region=$AWS_DEFAULT_REGION" -o "s3.bucket-lookup=$RESTIC_S3_BUCKET_LOOKUP")

# Refuse to initialize a new repository implicitly. A one-time init must be
# performed and recorded separately by an authorized operator.
"${restic_cmd[@]}" snapshots --json >/dev/null 2>&1 ||
  fail "Restic repository is not initialized or is unreachable; do not auto-initialize it."

work="$(mktemp -d)"
chmod 700 "$work"
trap 'rm -rf "$work"' EXIT
log="$work/backup.jsonl"

if ! "${restic_cmd[@]}" backup "$source_dir" --one-file-system --host "$RESTIC_HOST" \
  --tag "$RESTIC_TAG" --json --no-progress >"$log" 2>/dev/null; then
  fail "Restic backup failed. Inspect restricted runner logs; file paths are intentionally not printed."
fi

python3 - "$log" <<'PY'
import json
import sys
summary = None
with open(sys.argv[1], encoding="utf-8") as handle:
    for line in handle:
        try:
            item = json.loads(line)
        except json.JSONDecodeError:
            continue
        if item.get("message_type") == "summary":
            summary = item
if summary is None or not summary.get("snapshot_id"):
    raise SystemExit("Restic did not emit a successful snapshot summary.")
print(
    "PASS: off-site Restic snapshot "
    + summary["snapshot_id"]
    + " files="
    + str(summary.get("total_files_processed", "unknown"))
    + " bytes="
    + str(summary.get("total_bytes_processed", "unknown"))
)
PY

read_subset="${RESTIC_READ_DATA_SUBSET:-5%}"
[[ "$read_subset" =~ ^([1-9]|[1-9][0-9]|100)%$ ]] ||
  fail "RESTIC_READ_DATA_SUBSET must be a percentage from 1% to 100%."
"${restic_cmd[@]}" check --read-data-subset="$read_subset"
if [[ "${DENTAL_RESTIC_VERIFY_FULL:-0}" == "1" ]]; then
  "${restic_cmd[@]}" check --read-data
fi

if [[ "$RESTIC_PRUNE_ENABLED" == "1" ]]; then
  # Pruning is opt-in until the data-retention policy has explicit approval.
  # The forget operation is scoped to this workload's host and tag.
  "${restic_cmd[@]}" forget --host "$RESTIC_HOST" --tag "$RESTIC_TAG" \
    --keep-daily "$RESTIC_KEEP_DAILY" \
    --keep-weekly "$RESTIC_KEEP_WEEKLY" \
    --keep-monthly "$RESTIC_KEEP_MONTHLY" --prune
  "${restic_cmd[@]}" check
fi
printf '%s\n' "PASS: off-site Restic backup and repository checks completed."
