#!/usr/bin/env bash
# Back up an OpenBao integrated-Raft snapshot to a dedicated Restic/S3 repository.
# The snapshot is sensitive. Keep seal/recovery material in a separate offline vault.
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }

: "${BAO_ADDR:?Set BAO_ADDR to the OpenBao HTTPS API origin}"
: "${BAO_CACERT:?Set BAO_CACERT to the trusted OpenBao CA certificate}"
: "${BAO_ROLE_ID:?Set the dedicated OpenBao snapshot-backup AppRole role ID}"
: "${BAO_SECRET_ID:?Inject the short-lived OpenBao snapshot-backup AppRole secret ID}"
: "${OPENBAO_RESTIC_REPOSITORY:?Set a dedicated off-site Restic S3 repository for OpenBao snapshots}"
: "${OPENBAO_RESTIC_PASSWORD_FILE:?Set the separate OpenBao Restic password file}"
: "${OPENBAO_AWS_ACCESS_KEY_ID:?Set the dedicated OpenBao backup S3 access key}"
: "${OPENBAO_AWS_SECRET_ACCESS_KEY:?Set the dedicated OpenBao backup S3 secret key}"
: "${OPENBAO_AWS_DEFAULT_REGION:?Set the OpenBao backup S3 region}"

command -v bao >/dev/null 2>&1 || fail "OpenBao CLI (bao) is required."
command -v restic >/dev/null 2>&1 || fail "Restic is required."
command -v python3 >/dev/null 2>&1 || fail "Python 3 is required."
[[ "$BAO_ADDR" == https://* ]] || fail "BAO_ADDR must use HTTPS."
[[ -f "$BAO_CACERT" && -r "$BAO_CACERT" ]] || fail "BAO_CACERT must be a readable CA certificate file."
unset BAO_SKIP_VERIFY VAULT_SKIP_VERIFY || true
export BAO_CLIENT_TIMEOUT="${BAO_CLIENT_TIMEOUT:-30m}"

python3 - "$BAO_ADDR" <<'PY'
import sys
from urllib.parse import urlsplit
parsed = urlsplit(sys.argv[1])
if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment or parsed.path not in ("", "/"):
    raise SystemExit("BAO_ADDR must be a clean HTTPS origin without credentials, query or fragment.")
try:
    _ = parsed.port
except ValueError as error:
    raise SystemExit("BAO_ADDR contains an invalid port.") from error
PY

OPENBAO_SNAPSHOT_DIR="${OPENBAO_SNAPSHOT_DIR:-/var/lib/dental-openbao-backup/snapshots}"
OPENBAO_RESTIC_CACHE_DIR="${OPENBAO_RESTIC_CACHE_DIR:-/var/cache/restic-openbao}"
OPENBAO_LAST_SUCCESS_FILE="${OPENBAO_LAST_SUCCESS_FILE:-/var/lib/dental-openbao-backup/last-success}"
[[ "$OPENBAO_SNAPSHOT_DIR" == /* && ! -L "$OPENBAO_SNAPSHOT_DIR" ]] ||
  fail "OPENBAO_SNAPSHOT_DIR must be an absolute non-symlink path."
[[ "$OPENBAO_RESTIC_CACHE_DIR" == /* && ! -L "$OPENBAO_RESTIC_CACHE_DIR" ]] ||
  fail "OPENBAO_RESTIC_CACHE_DIR must be an absolute non-symlink path."
mkdir -p "$OPENBAO_SNAPSHOT_DIR" "$OPENBAO_RESTIC_CACHE_DIR"
chmod 700 "$OPENBAO_SNAPSHOT_DIR" "$OPENBAO_RESTIC_CACHE_DIR"
[[ ! -L "$OPENBAO_SNAPSHOT_DIR" && ! -L "$OPENBAO_RESTIC_CACHE_DIR" ]] ||
  fail "Snapshot and cache paths cannot be symlinks."

# Prevent the CLI from loading a cached administrator token from ~/.vault-token.
unset BAO_TOKEN || true
export BAO_TOKEN_PATH=/dev/null
stage_dir=""
cleanup() {
  if [[ -n "${BAO_TOKEN:-}" ]]; then
    if ! BAO_TOKEN="$BAO_TOKEN" bao token revoke -self >/dev/null 2>&1; then
      printf '%s\n' "WARNING: could not revoke the temporary OpenBao snapshot token; it will expire by TTL." >&2
    fi
    unset BAO_TOKEN
  fi
  if [[ -n "${stage_dir:-}" && -d "$stage_dir" ]]; then
    rm -rf -- "$stage_dir"
  fi
}
trap cleanup EXIT

# Fail closed if the cluster is sealed, unavailable or not using integrated Raft.
bao status >/dev/null 2>&1 || fail "OpenBao status failed or the cluster is sealed."

# Obtain a short-lived token from a dedicated read-only AppRole; never persist the token.
BAO_AUTH_MOUNT="${BAO_AUTH_MOUNT:-approle}"
[[ "$BAO_AUTH_MOUNT" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$ ]] ||
  fail "BAO_AUTH_MOUNT must be a valid relative auth mount path."
login_payload="$(python3 - <<'PY'
import json
import os
print(json.dumps({
    "role_id": os.environ["BAO_ROLE_ID"],
    "secret_id": os.environ["BAO_SECRET_ID"],
}))
PY
)"
login_json="$(printf '%s' "$login_payload" | bao write -format=json "auth/$BAO_AUTH_MOUNT/login" -)"
unset login_payload
BAO_TOKEN="$(printf '%s' "$login_json" | python3 -c '
import json, sys
try:
    payload = json.load(sys.stdin)
    token = payload.get("auth", {}).get("client_token")
except (json.JSONDecodeError, AttributeError, TypeError):
    token = None
if not isinstance(token, str) or not token:
    raise SystemExit("OpenBao AppRole login did not return a client token.")
print(token)
')"
[[ -n "$BAO_TOKEN" ]] || fail "OpenBao AppRole login returned an empty token."
unset login_json BAO_SECRET_ID BAO_ROLE_ID
restic version | grep -F "restic 0.20.0" >/dev/null ||
  fail "This backup job requires the reviewed Restic 0.20.0 binary."

stage_dir="$(mktemp -d "$OPENBAO_SNAPSHOT_DIR/.snapshot.XXXXXX")"
chmod 700 "$stage_dir"
snapshot_file="$stage_dir/openbao-raft.snapshot"

# This command follows the OpenBao leader redirect by default. Do not set BAO_DISABLE_REDIRECTS.
BAO_TOKEN="$BAO_TOKEN" bao operator raft snapshot save "$snapshot_file"
[[ -s "$snapshot_file" ]] || fail "OpenBao returned an empty Raft snapshot."
# Revoke immediately after the snapshot stream closes; the Restic process never receives the token.
if BAO_TOKEN="$BAO_TOKEN" bao token revoke -self >/dev/null 2>&1; then
  unset BAO_TOKEN
else
  printf '%s\n' "WARNING: immediate OpenBao token revocation failed; cleanup will retry." >&2
fi

snapshot_sha256="$(sha256sum "$snapshot_file" | awk '{print $1}')"
snapshot_size="$(stat -c '%s' "$snapshot_file")"
bao_version="$(bao version | head -n 1 | tr -d '\r')"
created_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cat > "$stage_dir/manifest.txt" <<EOF
snapshot_created_at_utc=$created_at
openbao_version=$bao_version
snapshot_sha256=$snapshot_sha256
snapshot_size_bytes=$snapshot_size
EOF
chmod 600 "$snapshot_file" "$stage_dir/manifest.txt"

# Use a separate bucket/prefix, S3 identity and Restic password for OpenBao state.
export RESTIC_REPOSITORY="$OPENBAO_RESTIC_REPOSITORY"
export RESTIC_PASSWORD_FILE="$OPENBAO_RESTIC_PASSWORD_FILE"
export AWS_ACCESS_KEY_ID="$OPENBAO_AWS_ACCESS_KEY_ID"
export AWS_SECRET_ACCESS_KEY="$OPENBAO_AWS_SECRET_ACCESS_KEY"
export AWS_DEFAULT_REGION="$OPENBAO_AWS_DEFAULT_REGION"
export RESTIC_CACHE_DIR="$OPENBAO_RESTIC_CACHE_DIR"
export RESTIC_TAG="openbao-raft-snapshot"
export RESTIC_HOST="openbao-kms-backup"
export RESTIC_KEEP_DAILY="${OPENBAO_RESTIC_KEEP_DAILY:-14}"
export RESTIC_KEEP_WEEKLY="${OPENBAO_RESTIC_KEEP_WEEKLY:-8}"
export RESTIC_KEEP_MONTHLY="${OPENBAO_RESTIC_KEEP_MONTHLY:-12}"
export RESTIC_PRUNE_ENABLED="${OPENBAO_RESTIC_PRUNE_ENABLED:-0}"
export DENTAL_BACKUP_SOURCE_DIR="$stage_dir"
export DENTAL_BACKUP_SOURCE_KIND="openbao-snapshot"
export RESTIC_READ_DATA_SUBSET="${OPENBAO_RESTIC_READ_DATA_SUBSET:-5%}"

"$REPO_ROOT/scripts/restic_backup_offsite.sh"

success_tmp="$OPENBAO_LAST_SUCCESS_FILE.tmp"
printf '%s %s\n' "$created_at" "$snapshot_sha256" > "$success_tmp"
chmod 600 "$success_tmp"
mv -f "$success_tmp" "$OPENBAO_LAST_SUCCESS_FILE"
printf '%s\n' "PASS: OpenBao Raft snapshot uploaded to the dedicated Restic repository."
