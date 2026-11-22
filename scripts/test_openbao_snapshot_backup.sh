#!/usr/bin/env bash
# Offline contract test for the OpenBao snapshot -> dedicated Restic backup wrapper.
# Fake OpenBao/Restic binaries are used; no network or real secrets are involved.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$repo_root/scripts/backup_openbao_snapshot.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/dental-openbao-backup-test.XXXXXXXX")"
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT

mkdir -p "$work/bin" "$work/snapshots" "$work/cache"
printf '%s\n' 'synthetic-ca' > "$work/ca.pem"
printf '%s\n' 'synthetic-restic-password' > "$work/password"
chmod 600 "$work/password"

cat > "$work/bin/bao" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$BAO_TEST_LOG"
[[ "${BAO_TOKEN_PATH:-}" == "/dev/null" ]] || exit 11
case "$1" in
  status) [[ -z "${BAO_TOKEN:-}" ]] || exit 12; exit 0 ;;
  version) printf '%s\n' 'OpenBao v2.7.3' ;;
  write)
    [[ "$2" == "-format=json" && "$3" == "auth/approle/login" && "$4" == "-" && -z "${BAO_TOKEN:-}" ]] || exit 9
    cat >/dev/null
    printf '%s\n' '{"auth":{"client_token":"synthetic-read-only-snapshot-token"}}'
    ;;
  operator)
    [[ "$2" == "raft" && "$3" == "snapshot" && "$4" == "save" && -n "${5:-}" && "${BAO_TOKEN:-}" == "synthetic-read-only-snapshot-token" ]] || exit 9
    printf '%s\n' 'synthetic OpenBao raft snapshot' > "$5"
    ;;
  token)
    [[ "$2" == "revoke" && "$3" == "-self" && "${BAO_TOKEN:-}" == "synthetic-read-only-snapshot-token" ]] || exit 9
    ;;
  *) printf 'unexpected bao command: %s\n' "$*" >&2; exit 8 ;;
esac
MOCK
chmod 0755 "$work/bin/bao"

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
      (( ${#args[@]} >= 2 )) || exit 8
      options+=("${args[0]}=${args[1]}")
      args=("${args[@]:2}")
      ;;
    *) break ;;
  esac
done
command="${args[0]:-}"
if [[ -n "$command" && ( -n "${AWS_PROFILE:-}" || -n "${AWS_DEFAULT_PROFILE:-}" || -n "${AWS_ENDPOINT_URL:-}" || -n "${AWS_ENDPOINT_URL_S3:-}" || -n "${AWS_SESSION_TOKEN:-}" || -n "${BAO_TOKEN:-}" || -n "${BAO_SECRET_ID:-}" || -n "${BAO_ROLE_ID:-}" ) ]]; then
  printf '%s\n' 'ambient AWS profile/endpoint/session token or OpenBao credentials leaked into Restic process' >&2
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
    printf '%s\n' '{"message_type":"summary","snapshot_id":"0123456789abcdef","total_files_processed":2,"total_bytes_processed":128}'
    ;;
  check) printf '%s\n' 'repository ok' ;;
  forget) printf '%s\n' 'retention ok' ;;
  *) printf 'unexpected restic command: %s\n' "$*" >&2; exit 9 ;;
esac
MOCK
MOCK
chmod 0755 "$work/bin/restic"

export PATH="$work/bin:$PATH"
export BAO_ADDR="https://openbao.example.test:8200"
export BAO_CACERT="$work/ca.pem"
export BAO_AUTH_MOUNT="approle"
export BAO_ROLE_ID="synthetic-role-id"
export BAO_SECRET_ID="synthetic-secret-id"
export BAO_CLIENT_TIMEOUT="30s"
export OPENBAO_RESTIC_REPOSITORY="s3:https://backup.example.net/dental-openbao-backups/raft-snapshots"
export OPENBAO_RESTIC_PASSWORD_FILE="$work/password"
export OPENBAO_AWS_ACCESS_KEY_ID="synthetic-openbao-access"
export OPENBAO_AWS_SECRET_ACCESS_KEY="synthetic-openbao-secret"
export OPENBAO_AWS_DEFAULT_REGION="eu-west-1"
export OPENBAO_SNAPSHOT_DIR="$work/snapshots"
export OPENBAO_RESTIC_CACHE_DIR="$work/cache"
export OPENBAO_LAST_SUCCESS_FILE="$work/last-success"
export OPENBAO_RESTIC_PRUNE_ENABLED=0
export RESTIC_TEST_LOG="$work/restic.log"
export BAO_TEST_LOG="$work/bao.log"

bash "$script"

[[ -s "$OPENBAO_LAST_SUCCESS_FILE" ]] || {
  printf '%s\n' 'FAIL: successful snapshot backup did not write its completion stamp.' >&2
  exit 1
}
grep -F "openbao-raft-snapshot" "$RESTIC_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: OpenBao snapshot was not tagged separately in Restic.' >&2
  exit 1
}
grep -F "openbao-kms-backup" "$RESTIC_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: OpenBao snapshot backup did not use its dedicated Restic host.' >&2
  exit 1
}
grep -F "write -format=json auth/approle/login" "$BAO_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: OpenBao AppRole login was not used for a short-lived token.' >&2
  exit 1
}
grep -F "token revoke -self" "$BAO_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: temporary OpenBao snapshot token was not revoked.' >&2
  exit 1
}
grep -F "openbao-raft.snapshot" "$BAO_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: OpenBao Raft snapshot command was not called.' >&2
  exit 1
}
if grep -F "forget " "$RESTIC_TEST_LOG" >/dev/null; then
  printf '%s\n' 'FAIL: OpenBao snapshot pruning must remain disabled by default.' >&2
  exit 1
fi
if find "$OPENBAO_SNAPSHOT_DIR" -mindepth 1 -maxdepth 1 -name '.snapshot.*' -print -quit | grep -q .; then
  printf '%s\n' 'FAIL: temporary OpenBao snapshot staging directory was not cleaned.' >&2
  exit 1
fi

OPENBAO_RESTIC_PRUNE_ENABLED=1 bash "$script"
grep -F "forget --host openbao-kms-backup --tag openbao-raft-snapshot --keep-daily 14 --keep-weekly 8 --keep-monthly 12 --prune" "$RESTIC_TEST_LOG" >/dev/null || {
  printf '%s\n' 'FAIL: explicit OpenBao retention opt-in was not applied with the configured scope.' >&2
  exit 1
}

BAO_ADDR="http://openbao.example.test:8200" bash "$script" >/dev/null 2>&1 && {
  printf '%s\n' 'FAIL: non-TLS OpenBao endpoint was accepted.' >&2
  exit 1
}

printf '%s\n' 'PASS: OpenBao snapshot backup, separate Restic repository, manifest, cleanup and opt-in retention.'
