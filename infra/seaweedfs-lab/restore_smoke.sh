#!/usr/bin/env bash
# Restic restore acceptance test for the SeaweedFS mini data volume.
# OpenBao stays running so the same Transit key can decrypt restored SSE-KMS objects.
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
ENV_FILE="$ROOT/infra/seaweedfs-lab/.env"
COMPOSE_FILE="$ROOT/infra/seaweedfs-lab/compose.yaml"
VOLUME_NAME="dental-seaweedfs-data"
if [[ "${DENTAL_SEAWEEDFS_RESTORE_CONFIRM:-}" != "SYNTHETIC_ONLY" ]]; then
  echo "Refusing destructive volume replacement. Set DENTAL_SEAWEEDFS_RESTORE_CONFIRM=SYNTHETIC_ONLY for the disposable lab only." >&2
  exit 2
fi
if [[ "${SEAWEEDFS_DATA_VOLUME:-$VOLUME_NAME}" != "$VOLUME_NAME" ]]; then
  echo "Refusing a non-lab volume name; this drill only accepts $VOLUME_NAME." >&2
  exit 2
fi
RESTORE_DIR="$(mktemp -d)"
FIXTURE_DIR="$(mktemp -d)"
RESTIC_PASSWORD_FILE="${RESTORE_DIR}.restic-password"
export RESTORE_FIXTURE_MANIFEST="$FIXTURE_DIR/fixture.json"
export RESTIC_PASSWORD="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
export RESTIC_REPOSITORY=/repo
# Keep the synthetic repository password separately with owner-only permissions
# so a failed local drill can be recovered after the shell exits.
(umask 077 && printf '%s' "$RESTIC_PASSWORD" > "$RESTIC_PASSWORD_FILE")
chmod 600 "$RESTIC_PASSWORD_FILE"

cleanup() {
  local status=$?
  if [[ "$status" -eq 0 || ! -f "$RESTORE_DIR/config" ]]; then
    rm -rf "$RESTORE_DIR" "$FIXTURE_DIR" "$RESTIC_PASSWORD_FILE"
  else
    echo "Restore drill failed (exit $status); keep the synthetic Restic snapshot at $RESTORE_DIR; fixture: $FIXTURE_DIR; password file (mode 0600): $RESTIC_PASSWORD_FILE." >&2
  fi
  return "$status"
}
trap cleanup EXIT

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing synthetic lab .env; run init.py first." >&2
  exit 2
fi
set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a
RESTIC_IMAGE="${RESTIC_IMAGE:-restic/restic:0.20.0}"
# Compose reads the root token from the protected .env file. Do not pass it to
# the restore-fixture process or unrelated child processes.
unset OPENBAO_ROOT_TOKEN

if ! docker volume inspect "$VOLUME_NAME" >/dev/null 2>&1; then
  echo "Expected synthetic Compose volume $VOLUME_NAME does not exist." >&2
  exit 2
fi
volume_project="$(docker volume inspect "$VOLUME_NAME" --format '{{ index .Labels "com.docker.compose.project" }}')"
volume_key="$(docker volume inspect "$VOLUME_NAME" --format '{{ index .Labels "com.docker.compose.volume" }}')"
if [[ "$volume_project" != "dental-seaweedfs-lab" || "$volume_key" != "seaweed_data" ]]; then
  echo "Refusing to replace a volume not labelled as dental-seaweedfs-lab/seaweed_data." >&2
  exit 2
fi

python3 "$ROOT/infra/seaweedfs-lab/restore_fixture.py" upload

docker compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" stop seaweedfs
docker compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" rm -f seaweedfs

docker run --rm \
  -v "$VOLUME_NAME:/data:ro" \
  -v "$RESTORE_DIR:/repo" \
  -e RESTIC_REPOSITORY -e RESTIC_PASSWORD \
  "$RESTIC_IMAGE" init

docker run --rm \
  -v "$VOLUME_NAME:/data:ro" \
  -v "$RESTORE_DIR:/repo" \
  -e RESTIC_REPOSITORY -e RESTIC_PASSWORD \
  "$RESTIC_IMAGE" backup /data

docker run --rm \
  -v "$RESTORE_DIR:/repo" \
  -e RESTIC_REPOSITORY -e RESTIC_PASSWORD \
  "$RESTIC_IMAGE" check

docker volume rm "$VOLUME_NAME"
docker volume create \
  --label com.docker.compose.project=dental-seaweedfs-lab \
  --label com.docker.compose.volume=seaweed_data \
  "$VOLUME_NAME" >/dev/null

docker run --rm \
  -v "$VOLUME_NAME:/data" \
  -v "$RESTORE_DIR:/repo" \
  -e RESTIC_REPOSITORY -e RESTIC_PASSWORD \
  "$RESTIC_IMAGE" restore latest --target /

docker compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" up -d seaweedfs

ready=false
for _ in $(seq 1 60); do
  status="$(curl -sS -o /dev/null -w '%{http_code}' http://127.0.0.1:8333/ || true)"
  if [[ "$status" != "000" ]]; then
    ready=true
    break
  fi
  sleep 2
done
if [[ "$ready" != true ]]; then
  docker compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" logs seaweedfs
  exit 1
fi

python3 "$ROOT/infra/seaweedfs-lab/restore_fixture.py" verify
docker run --rm \
  -v "$RESTORE_DIR:/repo" \
  -e RESTIC_REPOSITORY -e RESTIC_PASSWORD \
  "$RESTIC_IMAGE" check
echo "PASS: stopped-volume Restic backup/restore preserved SeaweedFS metadata and SSE-KMS object bytes."
