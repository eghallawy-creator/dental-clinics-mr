#!/usr/bin/env bash
# Restic restore acceptance test for the SeaweedFS mini data volume.
# OpenBao stays running so the same Transit key can decrypt restored SSE-KMS objects.
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
ENV_FILE="$ROOT/infra/seaweedfs-lab/.env"
COMPOSE_FILE="$ROOT/infra/seaweedfs-lab/compose.yaml"
VOLUME_NAME="${SEAWEEDFS_DATA_VOLUME:-dental-seaweedfs-data}"
RESTORE_DIR="$(mktemp -d)"
export RESTORE_FIXTURE_MANIFEST="$RESTORE_DIR/fixture.json"
export RESTIC_PASSWORD="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
export RESTIC_REPOSITORY=/repo

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing synthetic lab .env; run init.py first." >&2
  exit 2
fi
set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a
RESTIC_IMAGE="${RESTIC_IMAGE:-restic/restic:0.20.0}"

cleanup() {
  rm -rf "$RESTORE_DIR"
}
trap cleanup EXIT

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
docker volume create "$VOLUME_NAME" >/dev/null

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
