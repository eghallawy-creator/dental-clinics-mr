#!/usr/bin/env python3
"""Encrypted SeaweedFS S3 round-trip using disposable synthetic bytes only."""
import os
import time
import uuid

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError, EndpointConnectionError

endpoint = os.environ.get("S3_ENDPOINT", "http://127.0.0.1:8333")
bucket = os.environ.get("S3_BUCKET", "dental-synthetic-lab")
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
        read_timeout=8,
        retries={"max_attempts": 1},
    ),
)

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

key = "synthetic-lab/" + uuid.uuid4().hex + ".png"
payload = b"\x89PNG\r\n\x1a\nSYNTHETIC-ONLY-SEAWEEDFS-ENCRYPTION-ROUNDTRIP"
put = client.put_object(
    Bucket=bucket,
    Key=key,
    Body=payload,
    ContentType="image/png",
    ServerSideEncryption="AES256",
)
assert put.get("ServerSideEncryption") == "AES256", put
head = client.head_object(Bucket=bucket, Key=key)
assert head.get("ServerSideEncryption") == "AES256", head
assert head["ContentLength"] == len(payload)
response = client.get_object(Bucket=bucket, Key=key)
assert response["ServerSideEncryption"] == "AES256", response
assert response["Body"].read() == payload
client.delete_object(Bucket=bucket, Key=key)
try:
    client.head_object(Bucket=bucket, Key=key)
except ClientError as error:
    assert error.response["ResponseMetadata"]["HTTPStatusCode"] == 404
else:
    raise AssertionError("Synthetic object was not deleted")
print("PASS: SeaweedFS S3 put/head/get/delete round-trip with SSE-S3 AES256")
