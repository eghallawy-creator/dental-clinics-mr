#!/usr/bin/env python3
"""Create a least-privilege SeaweedFS AppRole config for the synthetic KMS lab."""

from __future__ import annotations

import json
import os
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any


def api(method: str, path: str, payload: dict[str, Any] | None = None) -> dict[str, Any]:
    address = os.environ["OPENBAO_ADDR"].rstrip("/")
    token = os.environ["OPENBAO_ROOT_TOKEN"]
    body = None if payload is None else json.dumps(payload).encode("utf-8")
    request = urllib.request.Request(
        address + "/v1/" + path.lstrip("/"),
        data=body,
        method=method,
        headers={
            "X-Vault-Token": token,
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            raw = response.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as error:
        detail = error.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"OpenBao {method} {path} returned HTTP {error.code}: {detail}") from error


def wait_until_ready() -> None:
    address = os.environ["OPENBAO_ADDR"].rstrip("/")
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        try:
            request = urllib.request.Request(address + "/v1/sys/health")
            with urllib.request.urlopen(request, timeout=2) as response:
                if response.status in (200, 429):
                    return
        except Exception:
            time.sleep(0.5)
    raise TimeoutError("OpenBao did not become ready within 60 seconds")


def ensure_mount(path: str, mount_type: str) -> None:
    mounts = api("GET", "sys/mounts").get("data", {})
    if path.rstrip("/") + "/" not in mounts:
        api("POST", "sys/mounts/" + path, {"type": mount_type})


def configure() -> None:
    wait_until_ready()
    key_name = os.environ.get("DENTAL_KMS_KEY_ID", "dental-medical-files")
    bucket = os.environ.get("S3_BUCKET", "dental-synthetic-lab")
    access_key = os.environ["DENTAL_S3_ACCESS_KEY"]
    secret_key = os.environ["DENTAL_S3_SECRET_KEY"]
    address = os.environ["OPENBAO_ADDR"]

    ensure_mount("transit", "transit")
    auth_methods = api("GET", "sys/auth").get("data", {})
    if "approle/" not in auth_methods:
        api("POST", "sys/auth/approle", {"type": "approle"})

    try:
        api("GET", f"transit/keys/{key_name}")
    except RuntimeError as error:
        if "HTTP 404" not in str(error):
            raise
        api("POST", f"transit/keys/{key_name}", {
            "type": "aes256-gcm96",
            "auto_rotate_period": "720h",
            # Synthetic lab only: allow the smoke test to exercise Transit backup/restore.
            "allow_plaintext_backup": True,
        })

    # Existing lab keys are also configured for the synthetic backup/restore drill.
    # Production keys should normally rely on protected OpenBao Raft snapshots instead.
    api("POST", f"transit/keys/{key_name}/config", {"allow_plaintext_backup": True})

    policy = f'''path "transit/encrypt/{key_name}" {{
  capabilities = ["update"]
}}
path "transit/decrypt/{key_name}" {{
  capabilities = ["update"]
}}
path "transit/keys/{key_name}" {{
  capabilities = ["read"]
}}
'''
    api("POST", "sys/policies/acl/seaweedfs-kms", {"policy": policy})
    api("POST", "auth/approle/role/seaweedfs-kms", {
        "policies": "seaweedfs-kms",
        "token_ttl": "1h",
        "token_max_ttl": "4h",
        "token_no_default_policy": True,
        "secret_id_ttl": "720h",
        "secret_id_num_uses": 0,
        "bind_secret_id": True,
    })

    role_response = api("GET", "auth/approle/role/seaweedfs-kms/role-id")
    role_id = role_response["data"]["role_id"]
    secret_response = api("POST", "auth/approle/role/seaweedfs-kms/secret-id", {})
    secret_id = secret_response["data"]["secret_id"]

    config = {
        "identities": [{
            "name": "dental-api",
            "credentials": [{
                "accessKey": access_key,
                "secretKey": secret_key,
            }],
            "actions": ["Admin", "Read", "Write", "List", "Tagging"],
        }],
        "kms": {
            "default_provider": "openbao",
            "providers": {
                "openbao": {
                    "type": "openbao",
                    "address": address,
                    "role_id": role_id,
                    "secret_id": secret_id,
                    "transit_path": "transit",
                    "request_timeout": 15,
                }
            },
            "buckets": {
                bucket: {"provider": "openbao"}
            },
        },
    }

    destination = Path("/config/s3.json")
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_suffix(".json.tmp")
    temporary.write_text(json.dumps(config, indent=2), encoding="utf-8")
    temporary.chmod(0o400)
    os.chown(temporary, 1000, 1000)
    temporary.replace(destination)
    os.chown(destination, 1000, 1000)
    destination.chmod(0o400)
    print("SeaweedFS S3 config created with a least-privilege OpenBao AppRole; root token was not exported.")


if __name__ == "__main__":
    configure()
