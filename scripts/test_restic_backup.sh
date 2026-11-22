#!/usr/bin/env bash
# Offline unit-style checks for scripts/restic_backup.sh; all paths and credentials are fake.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$repo_root/scripts/restic_backup.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/dental-restic-ops-test.XXXXXXXX")"
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT

mkdir -p "$work/bin" "$work/source"
printf '%s\n' 'fake-password' > "$work/password"
chmod 600 "$work/password"
printf '%s\n' '# comment line' "  $work/source  " > "$work/paths.txt"
cat > "$work/bin/restic" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RESTIC_TEST_LOG"
MOCK
chmod 0755 "$work/bin/restic"

export PATH="$work/bin:$PATH"
export RESTIC_REPOSITORY="local:$work/repository"
export RESTIC_PASSWORD_FILE="$work/password"
export RESTIC_SOURCE_PATHS_FILE="$work/paths.txt"
export RESTIC_TEST_LOG="$work/restic.log"

bash "$script"
grep -F "backup --quiet" "$RESTIC_TEST_LOG" >/dev/null
grep -F -- "$work/source" "$RESTIC_TEST_LOG" >/dev/null
grep -F "check --read-data-subset=5%" "$RESTIC_TEST_LOG" >/dev/null

printf '%s\n' '/' > "$work/paths.txt"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: root path was accepted as a Restic source.' >&2
  exit 1
fi

printf '%s\n' '/proc' > "$work/paths.txt"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: protected system path was accepted as a Restic source.' >&2
  exit 1
fi

chmod 644 "$work/password"
printf '%s\n' "$work/source" > "$work/paths.txt"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: group/world-readable Restic password file was accepted.' >&2
  exit 1
fi

printf '%s\n' 'PASS: Restic operator script source allow-list and secret-file guards.'
