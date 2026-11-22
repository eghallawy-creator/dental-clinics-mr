#!/usr/bin/env bash
# Synthetic-only Restic round-trip against an explicitly configured S3-compatible endpoint.
# Never reads application databases or patient directories; never deletes remote objects.
set -euo pipefail
umask 077

if [[ "${DENTAL_RESTIC_S3_DRILL_CONFIRM:-}" != "SYNTHETIC_ONLY" ]]; then
  printf '%s\n' 'Refusing to run: set DENTAL_RESTIC_S3_DRILL_CONFIRM=SYNTHETIC_ONLY' >&2
  exit 2
fi
command -v restic >/dev/null || { printf '%s\n' 'Restic binary not installed.' >&2; exit 3; }
command -v python3 >/dev/null || { printf '%s\n' 'Python 3 is required.' >&2; exit 3; }

: "${DENTAL_S3_ENDPOINT:?Set DENTAL_S3_ENDPOINT}"
: "${DENTAL_S3_BUCKET:?Set DENTAL_S3_BUCKET}"
: "${DENTAL_S3_ACCESS_KEY:?Set DENTAL_S3_ACCESS_KEY}"
: "${DENTAL_S3_SECRET_KEY:?Set DENTAL_S3_SECRET_KEY}"
region="${DENTAL_S3_REGION:-us-east-1}"

python3 - "$DENTAL_S3_ENDPOINT" "${DENTAL_ALLOW_INSECURE_S3_TEST:-0}" "$DENTAL_S3_BUCKET" <<'PY'
import re, sys
from urllib.parse import urlsplit
endpoint, allow_insecure, bucket = sys.argv[1:]
parsed = urlsplit(endpoint)
if parsed.scheme not in ("https", "http") or not parsed.hostname or parsed.username or parsed.password:
    raise SystemExit("S3 endpoint must be an HTTP(S) origin without embedded credentials.")
if parsed.path not in ("", "/") or parsed.query or parsed.fragment:
    raise SystemExit("S3 endpoint must not contain a path, query, or fragment.")
if parsed.scheme != "https" and not (
    allow_insecure == "1" and parsed.hostname in ("127.0.0.1", "localhost", "seaweedfs")
):
    raise SystemExit("HTTPS is required except for an explicitly enabled isolated synthetic endpoint.")
if not re.fullmatch(r"[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]", bucket):
    raise SystemExit("S3 bucket name must be 3-63 lowercase DNS-compatible characters.")
PY

work="$(mktemp -d "${TMPDIR:-/tmp}/dental-restic-s3-synthetic.XXXXXXXX")"
cleanup() {
  if [[ -n "$work" && -d "$work" && "$work" == */dental-restic-s3-synthetic.* ]]; then
    rm -rf -- "$work"
  fi
}
trap cleanup EXIT

mkdir -p "$work/source" "$work/restore"
printf '%s\n' 'FAKE Dental MR remote S3 backup rehearsal; NO PATIENT DATA.' > "$work/source/fixture.txt"
python3 -c 'import secrets; print(secrets.token_urlsafe(48))' > "$work/password"
chmod 600 "$work/password"

# Ignore ambient AWS profiles/roles. Only explicitly supplied keys are used.
unset AWS_PROFILE AWS_SHARED_CREDENTIALS_FILE AWS_CONFIG_FILE AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN \
  AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_SESSION_TOKEN || true
export AWS_ACCESS_KEY_ID="$DENTAL_S3_ACCESS_KEY"
export AWS_SECRET_ACCESS_KEY="$DENTAL_S3_SECRET_KEY"
export AWS_DEFAULT_REGION="$region"
export AWS_EC2_METADATA_DISABLED=true

run_id="$(python3 -c 'import secrets; print(secrets.token_hex(8))')"
repository="s3:${DENTAL_S3_ENDPOINT}/${DENTAL_S3_BUCKET}/dental-synthetic/${run_id}"
restic_s3() {
  env -u RESTIC_REPOSITORY -u RESTIC_PASSWORD \
    restic --repo "$repository" --password-file "$work/password" \
      -o "s3.region=$region" -o s3.bucket-lookup=path "$@"
}
restic_s3 init >/dev/null
restic_s3 backup "$work/source" --tag dental-synthetic-only >/dev/null
restic_s3 check --read-data >/dev/null
restic_s3 restore latest --target "$work/restore" >/dev/null

mapfile -d '' recovered < <(find "$work/restore" -type f -name fixture.txt -print0)
if [[ "${#recovered[@]}" != 1 ]] || ! cmp -s -- "$work/source/fixture.txt" "${recovered[0]}"; then
  printf '%s\n' 'FAIL: remote Restic restore did not match the synthetic fixture.' >&2
  exit 1
fi
printf '%s\n' 'PASS: encrypted Restic S3 init, backup, full data check, restore and byte comparison.'
