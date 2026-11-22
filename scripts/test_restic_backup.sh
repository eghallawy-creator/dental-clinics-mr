#!/usr/bin/env bash
# Offline unit-style checks for scripts/restic_backup.sh; all paths and credentials are fake.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$repo_root/scripts/restic_backup.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/dental-restic-ops-test.XXXXXXXX")"
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT

mkdir -p "$work/bin" "$work/source" "$work/cache"
printf '%s\n' 'fake-password' > "$work/password"
chmod 600 "$work/password"
printf '%s\n' '# comment line' "  $work/source  " > "$work/paths.txt"
chmod 600 "$work/paths.txt"
cat > "$work/bin/restic" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "version" ]]; then
  printf '%s\n' 'restic 0.20.0 compiled with go1.24.0'
  exit 0
fi
args=("$@")
options=()
while (( ${#args[@]} > 0 )); do
  case "${args[0]}" in
    -o|--repo|--password-file)
      (( ${#args[@]} >= 2 )) || exit 8
      options+=("${args[0]}=${args[1]}")
      args=("${args[@]:2}")
      ;;
    *) break ;;
  esac
done
if [[ -n "${args[0]:-}" && ( -n "${AWS_PROFILE:-}" || -n "${AWS_DEFAULT_PROFILE:-}" || -n "${AWS_ENDPOINT_URL:-}" || -n "${AWS_ENDPOINT_URL_S3:-}" || -n "${AWS_SESSION_TOKEN:-}" ) ]]; then
  printf '%s\n' 'ambient AWS profile/endpoint/session token leaked into Restic process' >&2
  exit 10
fi
if [[ -n "${args[0]:-}" && "${AWS_EC2_METADATA_DISABLED:-}" != "true" ]]; then
  printf '%s\n' 'AWS metadata credentials were not disabled' >&2
  exit 11
fi
printf '%s\n' "${args[*]}" >> "$RESTIC_TEST_LOG"
printf 'OPTIONS %s\n' "${options[*]}" >> "$RESTIC_TEST_LOG"
MOCK
chmod 0755 "$work/bin/restic"

export PATH="$work/bin:$PATH"
export RESTIC_REPOSITORY="s3:https://backup.example.invalid/dental-synthetic/restic"
export RESTIC_PASSWORD_FILE="$work/password"
export RESTIC_SOURCE_PATHS_FILE="$work/paths.txt"
export RESTIC_CACHE_DIR="$work/cache"
export RESTIC_TEST_LOG="$work/restic.log"
export AWS_ACCESS_KEY_ID="synthetic-access-key"
export AWS_SECRET_ACCESS_KEY="synthetic-secret-key"
export AWS_DEFAULT_REGION="us-east-1"
export RESTIC_S3_BUCKET_LOOKUP="auto"
export AWS_PROFILE="must-be-ignored"
export AWS_ENDPOINT_URL="http://attacker.invalid"

bash "$script"
grep -F "OPTIONS --repo=$RESTIC_REPOSITORY --password-file=$RESTIC_PASSWORD_FILE -o=s3.region=us-east-1 -o=s3.bucket-lookup=auto" "$RESTIC_TEST_LOG" >/dev/null
grep -F "backup --quiet --one-file-system" "$RESTIC_TEST_LOG" >/dev/null
grep -F -- "$work/source" "$RESTIC_TEST_LOG" >/dev/null
grep -F "check --read-data-subset=5%" "$RESTIC_TEST_LOG" >/dev/null

RESTIC_REPOSITORY="file://$work/repository"
export RESTIC_REPOSITORY
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: local file repository was accepted for scheduled off-site backups.' >&2
  exit 1
fi
export RESTIC_REPOSITORY="s3:https://backup.example.invalid/dental-synthetic/restic"

RESTIC_REPOSITORY="s3:https://user:pass@backup.example.invalid/dental-synthetic/restic"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: embedded S3 credentials were accepted.' >&2
  exit 1
fi
RESTIC_REPOSITORY="s3:https://127.0.0.1:9000/dental-synthetic/restic"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: loopback S3 endpoint was accepted as off-site.' >&2
  exit 1
fi
RESTIC_REPOSITORY="s3:https://seaweedfs:8333/dental-synthetic/restic"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: synthetic SeaweedFS endpoint was accepted as production off-site storage.' >&2
  exit 1
fi
export RESTIC_REPOSITORY="s3:https://backup.example.invalid/dental-synthetic/restic"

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
printf '%s\n' '/var/lib/pgbackrest' > "$work/paths.txt"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: pgBackRest repository path was accepted as a Restic source.' >&2
  exit 1
fi

chmod 644 "$work/password"
printf '%s\n' "$work/source" > "$work/paths.txt"
chmod 600 "$work/paths.txt"
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: group/world-readable Restic password file was accepted.' >&2
  exit 1
fi
chmod 600 "$work/password"

ln -s "$work/password" "$work/password-link"
RESTIC_PASSWORD_FILE="$work/password-link"
export RESTIC_PASSWORD_FILE
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: symlinked Restic password file was accepted.' >&2
  exit 1
fi
RESTIC_PASSWORD_FILE="$work/password"
export RESTIC_PASSWORD_FILE

ln -s "$work/cache" "$work/cache-link"
RESTIC_CACHE_DIR="$work/cache-link"
export RESTIC_CACHE_DIR
if bash "$script" >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: symlinked Restic cache directory was accepted.' >&2
  exit 1
fi

printf '%s\n' 'PASS: Restic HTTPS repository, source allow-list, AWS environment, cache and secret-file guards.'
