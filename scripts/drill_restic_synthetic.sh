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
restic_local backup "$work/source" --tag dental-synthetic-only >/dev/null
restic_local check >/dev/null
restic_local restore latest --target "$work/restore" >/dev/null

mapfile -d '' recovered < <(find "$work/restore" -type f -name fixture.txt -print0)
if [[ "${#recovered[@]}" != 1 ]] ||
   ! cmp -s -- "$work/source/fixture.txt" "${recovered[0]}"; then
  printf '%s\n' 'FAIL: synthetic restic restore did not match the fixture' >&2
  exit 1
fi

printf '%s\n' 'PASS: synthetic restic backup, check, restore and byte comparison'
