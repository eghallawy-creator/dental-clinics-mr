#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
umask 077

command -v docker >/dev/null 2>&1 || { echo "Docker is required" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "Python 3 is required" >&2; exit 1; }
python3 -c 'import boto3' >/dev/null 2>&1 || {
  echo "Install boto3 first: python3 -m pip install boto3" >&2
  exit 1
}

docker compose -f compose.yaml up -d openbao
for attempt in $(seq 1 60); do
  if docker compose -f compose.yaml exec -T openbao bao status -address=http://127.0.0.1:8200 >/dev/null 2>&1; then
    break
  fi
  if [ "$attempt" -eq 60 ]; then
    echo "OpenBao did not become ready" >&2
    exit 1
  fi
  sleep 1
done

export BAO_ADDR="http://127.0.0.1:8200"
export BAO_TOKEN="dental-kms-lab-root"

docker compose -f compose.yaml exec -T -e BAO_ADDR -e BAO_TOKEN openbao \
  bao secrets enable -path=transit transit >/dev/null 2>&1 || true

if ! docker compose -f compose.yaml exec -T -e BAO_ADDR -e BAO_TOKEN openbao \
  bao read transit/keys/dental-medical-files >/dev/null 2>&1; then
  docker compose -f compose.yaml exec -T -e BAO_ADDR -e BAO_TOKEN openbao \
    bao write -f transit/keys/dental-medical-files type=aes256-gcm96
fi

docker compose -f compose.yaml exec -T -e BAO_ADDR -e BAO_TOKEN openbao \
  bao policy write seaweedfs-medical-files - < openbao-policy.hcl

KMS_TOKEN="$(
  docker compose -f compose.yaml exec -T -e BAO_ADDR -e BAO_TOKEN openbao \
    bao token create -policy=seaweedfs-medical-files -ttl=1h -field=token | tr -d '\r\n'
)"
test -n "$KMS_TOKEN"

cat > s3-kms.json <<EOF
{
  "identities": [
    {
      "name": "synthetic-bootstrap",
      "credentials": [
        {"accessKey": "dental-kms-admin", "secretKey": "synthetic-admin-secret"}
      ],
      "actions": ["Admin"]
    },
    {
      "name": "medical-api",
      "credentials": [
        {"accessKey": "dental-medical-api", "secretKey": "synthetic-medical-api-secret"}
      ],
      "actions": [
        "Read:dental-medical-files",
        "Write:dental-medical-files"
      ]
    }
  ],
  "kms": {
    "default_provider": "openbao",
    "providers": {
      "openbao": {
        "type": "openbao",
        "address": "http://openbao:8200",
        "token": "$KMS_TOKEN",
        "transit_path": "transit",
        "request_timeout": 30
      }
    }
  }
}
EOF
chmod 600 s3-kms.json

docker compose -f compose.yaml up -d seaweedfs
echo "KMS lab services started. Run: python3 smoke_kms.py"
