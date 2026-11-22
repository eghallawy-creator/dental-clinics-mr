#!/usr/bin/env bash
# Local, opt-in restic backup/restore rehearsal. SYNTHETIC fixture only.
# This script NEVER reads application databases or patient directories.
set -euo pipefail
umask 077

if [[ "${DENTAL_RESTIC_DRILL_CONFIRM:-}" != "SYNTHETIC_ONLY" ]]; then
  printf '%s\n' 'Refusing to run: set DENTAL_RESTIC_DRILL_CONFIRM=SYNTHETIC_ONLY' >&2
  exit 2
fi

command -v restic >/dev/null || {
  printf '%s\n' 'restic binary not installed; install the official upstream tool.' >&2
  exit 3
}
command -v python3 >/dev/null || exit 3

restic version | grep -F "restic 0.20.0" >/dev/null || {
  printf '%s\\n' 'This drill requires the pinned Restic 0.20.0 binary.' >&2
  exit 3
}

work="$(mktemp -d "${TMPDIR:-/tmp}/dental-synthetic-restic.XXXXXXXX")"
cleanup() {
  # Never delete a user path. Only the fresh temp directory created above.
  if [[ -n "$work" && -d "$work" && "$work" == */dental-synthetic-restic.* ]]; then
    rm -rf -- "$work"
  fi
}
trap cleanup EXIT

mkdir -p "$work/source" "$work/restore"
printf '%s\n' 'FAKE Dental MR backup restore rehearsal; NO PATIENT DATA.' \
  > "$work/source/fixture.txt"
python3 -c 'import secrets; print(secrets.token_urlsafe(48))' > "$work/password"
chmod 600 "$work/password"
repo="$work/repository"

restic_local() {
  env -u RESTIC_REPOSITORY -u RESTIC_PASSWORD -u RESTIC_PASSWORD_FILE \
    restic --repo "$repo" --password-file "$work/password" "$@"
}

restic_local init >/dev/null

# Prove repository encryption is enforced: an unrelated password must not
# authenticate or list snapshots from the initialized repository.
printf '%s\\n' 'intentionally-wrong-synthetic-restic-password' > "$work/wrong-password"
chmod 600 "$work/wrong-password"
if env -u RESTIC_REPOSITORY -u RESTIC_PASSWORD -u RESTIC_PASSWORD_FILE \\
  restic --repo "$repo" --password-file "$work/wrong-password" snapshots >/dev/null 2>&1; then
  printf '%s\\n' 'FAIL: Restic accepted an incorrect repository password' >&2
  exit 1
fi

restic_local backup "$work/source" --tag dental-synthetic-only >/dev/null
restic_local check --read-data >/dev/null
restic_local restore latest --target "$work/restore" >/dev/null

mapfile -d '' recovered < <(find "$work/restore" -type f -name fixture.txt -print0)
if [[ "${#recovered[@]}" != 1 ]] ||
   ! cmp -s -- "$work/source/fixture.txt" "${recovered[0]}"; then
  printf '%s\n' 'FAIL: synthetic restic restore did not match the fixture' >&2
  exit 1
fi

source_sha256="$(sha256sum "$work/source/fixture.txt" | awk '{print $1}')"
restored_sha256="$(sha256sum "${recovered[0]}" | awk '{print $1}')"
snapshot_json="$(restic_local snapshots --json)"
snapshot_id="$(python3 -c 'import json,sys; items=json.load(sys.stdin); assert len(items) == 1; print(items[0]["id"])' <<< "$snapshot_json")"
restic_version="$(restic version | awk '{print $2}')"

if [[ -n "${DENTAL_RESTIC_DRILL_REPORT:-}" ]]; then
  python3 - "${DENTAL_RESTIC_DRILL_REPORT}" "$snapshot_id" "$source_sha256" "$restored_sha256" "$restic_version" <<'PY'
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

report_path, snapshot_id, source_sha256, restored_sha256, restic_version = sys.argv[1:]
report = {
    "schema_version": 1,
    "status": "passed",
    "drill": "restic-encrypted-synthetic-file-restore",
    "generated_at_utc": datetime.now(timezone.utc).isoformat(),
    "restic_version": restic_version,
    "snapshot_id": snapshot_id,
    "source_sha256": source_sha256,
    "restored_sha256": restored_sha256,
    "sha256_match": source_sha256 == restored_sha256,
    "repository_check": "passed-with-read-data",
    "wrong_password_rejected": True,
    "synthetic_data_only": True,
}
assert report["sha256_match"], "restored file hash differs from source"
path = Path(report_path)
path.parent.mkdir(parents=True, exist_ok=True)
with path.open("x", encoding="utf-8") as stream:
    json.dump(report, stream, indent=2, sort_keys=True)
    stream.write("\n")
PY
fi

printf '%s\n' 'PASS: encrypted Restic backup, full data check, restore and SHA-256 equality'
