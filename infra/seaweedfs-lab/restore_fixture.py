#!/usr/bin/env python3
"""Upload/verify a synthetic SSE-KMS object around a SeaweedFS volume restore."""
import base64
import hashlib
import json
import os
from pathlib import Path
import sys
import uuid

import boto3
from botocore.config import Config

endpoint = os.environ.get("S3_ENDPOINT", "http://127.0.0.1:8333")
bucket = os.environ.get("S3_BUCKET", "dental-synthetic-lab")
kms_key_id = os.environ.get("DENTAL_KMS_KEY_ID", "dental-medical-files")
manifest_path = Path(os.environ["RESTORE_FIXTURE_MANIFEST"])
client = boto3.client(
    "s3",
    endpoint_url=endpoint,
    region_name="us-east-1",
    aws_access_key_id=os.environ["DENTAL_S3_ACCESS_KEY"],
    aws_secret_access_key=os.environ["DENTAL_S3_SECRET_KEY"],
    config=Config(signature_version="s3v4", s3={"addressing_style": "path"}, connect_timeout=3, read_timeout=15),
)
payload = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/nWQAAAAASUVORK5CYII="
)


def upload() -> None:
    key = "synthetic-restore/" + uuid.uuid4().hex + ".png"
    response = client.put_object(
        Bucket=bucket,
        Key=key,
        Body=payload,
        ContentType="image/png",
        ServerSideEncryption="aws:kms",
        SSEKMSKeyId=kms_key_id,
    )
    assert response.get("ServerSideEncryption") == "aws:kms", response
    assert response.get("SSEKMSKeyId") == kms_key_id, response
    manifest = {
        "key": key,
        "payload": base64.b64encode(payload).decode("ascii"),
        "sha256": hashlib.sha256(payload).hexdigest(),
        "kms_key_id": kms_key_id,
    }
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
    if os.name == "posix":
        manifest_path.chmod(0o600)
    print("PASS: synthetic KMS restore fixture uploaded.")


def verify() -> None:
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    expected = base64.b64decode(manifest["payload"])
    response = client.get_object(Bucket=bucket, Key=manifest["key"])
    assert response.get("ServerSideEncryption") == "aws:kms", response
    assert response.get("SSEKMSKeyId") == manifest["kms_key_id"], response
    actual = response["Body"].read()
    assert actual == expected
    assert hashlib.sha256(actual).hexdigest() == manifest["sha256"]
    client.delete_object(Bucket=bucket, Key=manifest["key"])
    manifest_path.unlink(missing_ok=True)
    print("PASS: Restic-restored SeaweedFS object decrypted through S3 and matched SHA-256.")


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("upload", "verify"):
        raise SystemExit("usage: restore_fixture.py upload|verify")
    upload() if sys.argv[1] == "upload" else verify()
