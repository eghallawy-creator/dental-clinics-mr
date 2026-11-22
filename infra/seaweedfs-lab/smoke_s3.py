#!/usr/bin/env python3
"""SSE-KMS and OpenBao key-rotation round-trip using synthetic bytes only."""
import json
import os
import time
import urllib.request
import uuid

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError, EndpointConnectionError

endpoint = os.environ.get("S3_ENDPOINT", "http://127.0.0.1:8333")
bucket = os.environ.get("S3_BUCKET", "dental-synthetic-lab")
kms_key_id = os.environ.get("DENTAL_KMS_KEY_ID", "dental-medical-files")
client = boto3.client(
    "s3",
    endpoint_url=endpoint,
    region_name="us-east-1",
    aws_access_key_id=os.environ["DENTAL_S3_ACCESS_KEY"],
    aws_secret_access_key=os.environ["DENTAL_S3_SECRET_KEY"],
    config=Config(
        signature_version="s3v4",
        s3={"addressing_style": "path"},
        connect_timeout=2,
        read_timeout=15,
        retries={"max_attempts": 1},
    ),
)


def rotate_openbao_key() -> None:
    address = os.environ.get("OPENBAO_ADDR", "http://127.0.0.1:8200").rstrip("/")
    token = os.environ["OPENBAO_ROOT_TOKEN"]
    request = urllib.request.Request(
        f"{address}/v1/transit/keys/{kms_key_id}/rotate",
        data=b"{}",
        method="POST",
        headers={"X-Vault-Token": token, "Content-Type": "application/json"},
    )
    with urllib.request.urlopen(request, timeout=10) as response:
        assert response.status in (200, 204)


def put_and_verify(key: str, payload: bytes) -> None:
    put = client.put_object(
        Bucket=bucket,
        Key=key,
        Body=payload,
        ContentType="image/png",
        ServerSideEncryption="aws:kms",
        SSEKMSKeyId=kms_key_id,
    )
    assert put.get("ServerSideEncryption") == "aws:kms", put
    assert put.get("SSEKMSKeyId") == kms_key_id, put

    head = client.head_object(Bucket=bucket, Key=key)
    assert head.get("ServerSideEncryption") == "aws:kms", head
    assert head.get("SSEKMSKeyId") == kms_key_id, head
    assert head["ContentLength"] == len(payload)

    response = client.get_object(Bucket=bucket, Key=key)
    assert response.get("ServerSideEncryption") == "aws:kms", response
    assert response.get("SSEKMSKeyId") == kms_key_id, response
    assert response["Body"].read() == payload


last_error = None
for _ in range(45):
    try:
        client.head_bucket(Bucket=bucket)
        break
    except EndpointConnectionError as error:
        last_error = error
        time.sleep(2)
    except ClientError as error:
        code = error.response.get("Error", {}).get("Code", "")
        if code in ("404", "NoSuchBucket", "NotFound"):
            client.create_bucket(Bucket=bucket)
            break
        last_error = error
        time.sleep(2)
else:
    raise RuntimeError("SeaweedFS S3 did not become ready") from last_error

key_before_rotation = "synthetic-lab/" + uuid.uuid4().hex + "-before-rotation.png"
key_after_rotation = "synthetic-lab/" + uuid.uuid4().hex + "-after-rotation.png"
payload_before = b"\x89PNG\r\n\x1a\nSYNTHETIC-ONLY-SEAWEEDFS-OPENBAO-ROTATION-BEFORE"
payload_after = b"\x89PNG\r\n\x1a\nSYNTHETIC-ONLY-SEAWEEDFS-OPENBAO-ROTATION-AFTER"

try:
    put_and_verify(key_before_rotation, payload_before)
    rotate_openbao_key()
    # Old object data keys must remain decryptable after Transit key rotation.
    response = client.get_object(Bucket=bucket, Key=key_before_rotation)
    assert response["Body"].read() == payload_before
    put_and_verify(key_after_rotation, payload_after)
finally:
    for key in (key_before_rotation, key_after_rotation):
        try:
            client.delete_object(Bucket=bucket, Key=key)
        except ClientError:
            pass

print("PASS: SeaweedFS SSE-KMS put/head/get, OpenBao Transit rotation, old-key decrypt and new-key encrypt.")
