#!/usr/bin/env bash
# Off-site Restic backup of a completed medical-object export.
# Never point this script at a live PostgreSQL data directory.
set -euo pipefail
umask 077

fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }

: "${RESTIC_REPOSITORY:?Set RESTIC_REPOSITORY to an off-site S3 repository}"
: "${RESTIC_PASSWORD_FILE:?Set RESTIC_PASSWORD_FILE to a mounted secret file}"
: "${DENTAL_BACKUP_SOURCE_DIR:?Set DENTAL_BACKUP_SOURCE_DIR to a completed object export}"
: "${AWS_ACCESS_KEY_ID:?Set an S3 backup identity}"
: "${AWS_SECRET_ACCESS_KEY:?Set an S3 backup identity}"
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

[[ -f "$RESTIC_PASSWORD_FILE" && ! -L "$RESTIC_PASSWORD_FILE" && -r "$RESTIC_PASSWORD_FILE" ]] ||
  fail "RESTIC_PASSWORD_FILE must be a readable regular file, not a symlink."
password_mode="$(stat -c '%a' "$RESTIC_PASSWORD_FILE")"
if (( (8#$password_mode & 077) != 0 )); then
  fail "RESTIC_PASSWORD_FILE must not be accessible by group or other users (use mode 0600 or 0400)."
fi

restic version | grep -F "restic 0.20.0" >/dev/null ||
  fail "This production wrapper requires the reviewed Restic 0.20.0 binary."

source_dir="$(realpath -e -- "$DENTAL_BACKUP_SOURCE_DIR")"
[[ -d "$source_dir" && "$source_dir" != "/" ]] ||
  fail "Backup source must be an existing non-root directory."
case "$source_dir" in
  /var/lib/postgresql|/var/lib/postgresql/*|/var/lib/pgbackrest|/var/lib/pgbackrest/*|/var/lib/docker|/var/lib/docker/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*)
    fail "Do not back up live database or Docker volume directories with Restic; use pgBackRest for PostgreSQL."
    ;;
esac
find "$source_dir" -mindepth 1 -type f -print -quit | grep -q . ||
  fail "Backup source contains no regular files."

export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-/var/cache/restic}"
export RESTIC_CACHE_DIR
mkdir -p "$RESTIC_CACHE_DIR"
chmod 700 "$RESTIC_CACHE_DIR"

# Refuse to initialize a new repository implicitly. A one-time init must be
# performed and recorded separately by an authorized operator.
restic snapshots --json >/dev/null 2>&1 ||
  fail "Restic repository is not initialized or is unreachable; do not auto-initialize it."

work="$(mktemp -d)"
chmod 700 "$work"
trap 'rm -rf "$work"' EXIT
log="$work/backup.jsonl"

if ! restic backup "$source_dir" --tag dental-medical-files --json --no-progress >"$log" 2>/dev/null; then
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

restic check
if [[ "${DENTAL_RESTIC_VERIFY_FULL:-0}" == "1" ]]; then
  restic check --read-data
fi
printf '%s\n' "PASS: off-site Restic repository metadata check completed."
