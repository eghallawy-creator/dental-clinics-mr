#!/usr/bin/env python3
"""Synthetic-only SeaweedFS SSE-KMS round-trip through OpenBao Transit."""
from __future__ import annotations

import os
import time
import uuid

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

ENDPOINT = os.getenv("S3_ENDPOINT", "http://127.0.0.1:8333")
REGION = os.getenv("S3_REGION", "us-east-1")
BUCKET = os.getenv("S3_BUCKET", "dental-medical-files")
KEY_ID = os.getenv("SSE_KMS_KEY_ID", "dental-medical-files")
ADMIN_ACCESS = os.getenv("S3_ADMIN_ACCESS_KEY", "dental-kms-admin")
ADMIN_SECRET = os.getenv("S3_ADMIN_SECRET_KEY", "synthetic-admin-secret")
APP_ACCESS = os.getenv("S3_ACCESS_KEY", "dental-medical-api")
APP_SECRET = os.getenv("S3_SECRET_KEY", "synthetic-medical-api-secret")

def client(access_key: str, secret_key: str):
    return boto3.client(
        "s3",
        endpoint_url=ENDPOINT,
        region_name=REGION,
        aws_access_key_id=access_key,
        aws_secret_access_key=secret_key,
        config=Config(s3={"addressing_style": "path"}, retries={"max_attempts": 3}),
    )

admin = client(ADMIN_ACCESS, ADMIN_SECRET)
app = client(APP_ACCESS, APP_SECRET)

for attempt in range(60):
    try:
        admin.list_buckets()
        break
    except Exception:
        if attempt == 59:
            raise
        time.sleep(1)

try:
    admin.create_bucket(Bucket=BUCKET)
except ClientError as exc:
    code = exc.response.get("Error", {}).get("Code", "")
    if code not in {"BucketAlreadyOwnedByYou", "BucketAlreadyExists"}:
        raise

object_key = "medical-files/" + uuid.uuid4().hex
payload = b"DENTAL-CLINICS-MR SYNTHETIC KMS ROUND-TRIP ONLY"

try:
    app.put_object(
        Bucket=BUCKET,
        Key=object_key,
        Body=payload,
        ContentType="application/octet-stream",
        ServerSideEncryption="aws:kms",
        SSEKMSKeyId=KEY_ID,
    )

    head = app.head_object(Bucket=BUCKET, Key=object_key)
    assert head.get("ServerSideEncryption") == "aws:kms", head
    assert head.get("SSEKMSKeyId") == KEY_ID, head

    downloaded = app.get_object(Bucket=BUCKET, Key=object_key)["Body"].read()
    assert downloaded == payload, "KMS decrypt round-trip returned different bytes"

    print("PASS: SeaweedFS SSE-KMS headers identify the configured OpenBao Transit key")
    print("PASS: OpenBao Transit decrypts the stored data key and the object round-trips")
finally:
    try:
        app.delete_object(Bucket=BUCKET, Key=object_key)
    except Exception:
        pass
