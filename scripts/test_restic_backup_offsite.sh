#!/usr/bin/env bash
# Offline tests for the off-site Restic wrapper. All data and credentials are fake.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$repo_root/scripts/restic_backup_offsite.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/dental-restic-offsite-test.XXXXXXXX")"
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT

mkdir -p "$work/bin" "$work/source/medical-files" "$work/cache"
chmod 700 "$work/source" "$work/source/medical-files"
printf '%s\n' 'synthetic medical object' > "$work/source/medical-files/0123456789abcdef0123456789abcdef"
chmod 600 "$work/source/medical-files/0123456789abcdef0123456789abcdef"
python3 - "$work/source" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
obj = root / "medical-files" / "0123456789abcdef0123456789abcdef"
data = obj.read_bytes()
manifest = {
    "schema_version": 1,
    "status": "complete",
    "snapshot_id": "synthetic-object-export-1",
    "source_bucket": "dental-medical-files",
    "source_prefix": "medical-files/",
    "export_started_at_utc": "2026-11-22T10:00:00Z",
    "export_completed_at_utc": "2026-11-22T10:02:00Z",
    "database_verification": {
        "snapshot_id": "synthetic-pg-snapshot-1",
        "snapshot_time_utc": "2026-11-22T09:59:59Z",
        "rows_checked": 1,
        "rows_matched": 1,
        "verified_at_utc": "2026-11-22T10:01:00Z",
    },
    "objects": [{
        "key": "medical-files/" + obj.name,
        "path": "medical-files/" + obj.name,
        "byte_length": len(data),
        "sha256_hex": hashlib.sha256(data).hexdigest().upper(),
    }],
}
raw = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode()
manifest_path = root / ".dental-export-manifest.json"
manifest_path.write_bytes(raw)
(root / ".dental-export-complete").write_text(hashlib.sha256(raw).hexdigest() + "\n", encoding="ascii")
manifest_path.chmod(0o600)
(root / ".dental-export-complete").chmod(0o600)
PY
chmod 700 "$work/source"
printf '%s\n' 'fake-restic-password' > "$work/password"
chmod 600 "$work/password"

cat > "$work/bin/restic" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "version" ]]; then
  printf '%s\n' 'restic 0.20.0 compiled with go1.23.0'
  exit 0
fi
args=("$@")
options=()
while (( ${#args[@]} > 0 )); do
  case "${args[0]}" in
    -o|--repo|--password-file)
      (( ${#args[@]} >= 2 )) || { printf '%s\n' 'missing global option value' >&2; exit 8; }
      options+=("${args[0]}=${args[1]}")
      args=("${args[@]:2}")
      ;;
    *) break ;;
  esac
done
command="${args[0]:-}"
if [[ -n "$command" && ( -n "${AWS_PROFILE:-}" || -n "${AWS_DEFAULT_PROFILE:-}" || -n "${AWS_ENDPOINT_URL:-}" || -n "${AWS_ENDPOINT_URL_S3:-}" ) ]]; then
  printf '%s\n' 'ambient AWS profile/endpoint leaked into Restic process' >&2
  exit 10
fi
if [[ -n "$command" && "${AWS_EC2_METADATA_DISABLED:-}" != "true" ]]; then
  printf '%s\n' 'AWS metadata credentials were not disabled' >&2
  exit 11
fi
printf '%s\n' "${args[*]}" >> "$RESTIC_TEST_LOG"
printf 'OPTIONS %s\n' "${options[*]}" >> "$RESTIC_TEST_LOG"
case "$command" in
  snapshots) printf '%s\n' '[]' ;;
  backup)
    [[ "${RESTIC_TEST_FAIL_BACKUP:-0}" == "1" ]] && exit 7
    printf '%s\n' '{"message_type":"summary","snapshot_id":"0123456789abcdef","total_files_processed":3,"total_bytes_processed":256}'
    ;;
  check) printf '%s\n' 'repository ok' ;;
  forget) printf '%s\n' 'retention ok' ;;
  *) printf 'unexpected restic command: %s\n' "$*" >&2; exit 9 ;;
esac
MOCK
chmod 0755 "$work/bin/restic"

export PATH="$work/bin:$PATH"
export RESTIC_REPOSITORY="s3:https://example.invalid/dental-clinic/medical-objects"
export RESTIC_PASSWORD_FILE="$work/password"
export RESTIC_CACHE_DIR="$work/cache"
export DENTAL_BACKUP_SOURCE_DIR="$work/source"
export DENTAL_MEDICAL_SOURCE_BUCKET="dental-medical-files"
export AWS_ACCESS_KEY_ID="synthetic-access-key"
export AWS_SECRET_ACCESS_KEY="synthetic-secret-key"
export AWS_DEFAULT_REGION="us-east-1"
export AWS_PROFILE="must-be-ignored"
export AWS_ENDPOINT_URL="http://attacker.invalid"
export RESTIC_TEST_LOG="$work/restic.log"
export RESTIC_TAG="synthetic-medical"
export RESTIC_HOST="synthetic-host"
export RESTIC_KEEP_DAILY=3
export RESTIC_KEEP_WEEKLY=2
export RESTIC_KEEP_MONTHLY=1
export RESTIC_PRUNE_ENABLED=1

bash "$script"
grep -F -- "OPTIONS -o=s3.region=us-east-1 -o=s3.bucket-lookup=auto" "$RESTIC_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: off-site Restic did not set deterministic S3 region and bucket lookup options.' >&2
  exit 1
}
backup_count_before="$(grep -c '^backup ' "$RESTIC_TEST_LOG" || true)"
snapshots_count_before="$(grep -c '^snapshots' "$RESTIC_TEST_LOG" || true)"
cp "$work/source/.dental-export-complete" "$work/marker.good"
printf '%s\n' 'tampered-marker' > "$work/source/.dental-export-complete"
chmod 600 "$work/source/.dental-export-complete"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: Restic accepted a medical export with a mismatched completion marker.' >&2
  exit 1
fi
cp "$work/marker.good" "$work/source/.dental-export-complete"
chmod 600 "$work/source/.dental-export-complete"
cp "$work/source/medical-files/0123456789abcdef0123456789abcdef" "$work/object.good"
printf '%s\n' 'synthetic medical objecT' > "$work/source/medical-files/0123456789abcdef0123456789abcdef"
chmod 600 "$work/source/medical-files/0123456789abcdef0123456789abcdef"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: Restic accepted a medical object whose SHA-256 differed from the manifest.' >&2
  exit 1
fi
cp "$work/object.good" "$work/source/medical-files/0123456789abcdef0123456789abcdef"
chmod 600 "$work/source/medical-files/0123456789abcdef0123456789abcdef"
if DENTAL_MEDICAL_SOURCE_BUCKET="wrong-medical-bucket" bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: Restic accepted a manifest for a different configured medical bucket.' >&2
  exit 1
fi
backup_count_after="$(grep -c '^backup ' "$RESTIC_TEST_LOG" || true)"
snapshots_count_after="$(grep -c '^snapshots' "$RESTIC_TEST_LOG" || true)"
[[ "$backup_count_before" == "$backup_count_after" && "$snapshots_count_before" == "$snapshots_count_after" ]] || {
  printf '%s\n' 'FAIL: Restic started a backup after source-manifest validation failed.' >&2
  exit 1
}
grep -F -- "--one-file-system" "$RESTIC_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: off-site backup did not restrict traversal to one filesystem.' >&2
  exit 1
}
grep -F "forget --host synthetic-host --tag synthetic-medical --keep-daily 3 --keep-weekly 2 --keep-monthly 1 --prune" "$RESTIC_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: tag/host-scoped Restic retention was not applied.' >&2
  exit 1
}
grep -F "check --read-data-subset=5%" "$RESTIC_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: off-site backup did not perform the default partial data check.' >&2
  exit 1
}
DENTAL_RESTIC_VERIFY_FULL=1 bash "$script"
grep -F "check --read-data" "$RESTIC_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: full Restic verification opt-in was ignored.' >&2
  exit 1
}
before_forget_count="$(grep -c '^forget ' "$RESTIC_TEST_LOG" || true)"
RESTIC_PRUNE_ENABLED=0 bash "$script"
after_forget_count="$(grep -c '^forget ' "$RESTIC_TEST_LOG" || true)"
[[ "$before_forget_count" == "$after_forget_count" ]] || {
  printf '%s\n' 'FAIL: Restic pruning ran while RESTIC_PRUNE_ENABLED=0.' >&2
  exit 1
}

RESTIC_REPOSITORY="local:$work/not-offsite" bash "$script" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: local Restic repository was accepted by off-site wrapper.' >&2
  exit 1
}

RESTIC_REPOSITORY="s3:http://example.invalid/bucket/prefix" bash "$script" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: non-TLS Restic repository was accepted by off-site wrapper.' >&2
  exit 1
}
RESTIC_REPOSITORY="s3:https://user:password@example.invalid/bucket/prefix" bash "$script" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: embedded repository credentials were accepted.' >&2
  exit 1
}

printf '%s\n' '/proc' > "$work/invalid-source"
DENTAL_BACKUP_SOURCE_DIR=/proc bash "$script" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: protected system path was accepted by off-site wrapper.' >&2
  exit 1
}

chmod 644 "$work/password"
bash "$script" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: weak Restic password permissions were accepted.' >&2
  exit 1
}
chmod 600 "$work/password"

ln -s "$work/password" "$work/password-link"
RESTIC_PASSWORD_FILE="$work/password-link" bash "$script" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: symlinked Restic password file was accepted.' >&2
  exit 1
}

ln -s "$work/cache" "$work/cache-link"
RESTIC_CACHE_DIR="$work/cache-link" bash "$script" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: symlinked Restic cache directory was accepted.' >&2
  exit 1
}

# Initialization and full verification must use the same strict off-site endpoint policy.
before_guard_calls="$(wc -l < "$RESTIC_TEST_LOG")"
RESTIC_REPOSITORY="s3:https://seaweedfs:8333/bucket/prefix" DENTAL_RESTIC_INIT_CONFIRM=I_UNDERSTAND \
  bash "$repo_root/scripts/restic_init_offsite.sh" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: Restic initialization accepted the synthetic SeaweedFS lab endpoint.' >&2
  exit 1
}
RESTIC_REPOSITORY="s3:https://seaweedfs:8333/bucket/prefix" \
  bash "$repo_root/scripts/restic_verify.sh" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: Restic verification accepted the synthetic SeaweedFS lab endpoint.' >&2
  exit 1
}
after_guard_calls="$(wc -l < "$RESTIC_TEST_LOG")"
[[ "$before_guard_calls" == "$after_guard_calls" ]] || {
  printf '%s\n' 'FAIL: init/verify reached Restic before rejecting the local S3 endpoint.' >&2
  exit 1
}

printf '%s\n' 'PASS: off-site Restic endpoint, source, AWS environment, cache and secret-file guards.'
