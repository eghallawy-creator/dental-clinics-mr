# Distributed object-storage foundation (review only)

**Status: draft infrastructure lab. Synthetic data only. Not approved for clinical use.**

## Decision

Use SeaweedFS as the first self-hosted, S3-compatible object-storage layer. Keep PostgreSQL as the system of record for clinic-scoped file metadata, authorization, lifecycle state, and audit events. Do not store image/video/document bytes in PostgreSQL rows.

The lab topology is deliberately small and isolated:

- one SeaweedFS master;
- three volume-server processes with separate persistent Docker volumes;
- one filer with a persistent metadata directory;
- one S3 gateway;
- an internal-only Docker network;
- the S3 port is published to host loopback only (127.0.0.1:8333).

This is a single-host functional lab, **not** a highly available or fault-tolerant cluster. Three containers on one physical host do not protect against host, disk, power, or site failure. Replication setting `001` is only a lab default and must be validated against the exact pinned SeaweedFS release and actual rack topology before production.

## Start the isolated lab

1. Choose and review a specific SeaweedFS release; do not use `latest`.
2. Create `infra/storage-lab/.env` locally (never commit it):

   ```dotenv
   SEAWEEDFS_IMAGE=chrislusf/seaweedfs:<PINNED_VERSION>
   ```

3. Copy `infra/storage-lab/s3.json.example` to `infra/storage-lab/s3.json` and replace every placeholder with independently generated random credentials. The file is git-ignored. It defines a bootstrap identity scoped to bucket administration and a separate runtime identity scoped to read/write/list on the application bucket. Do not reuse either credential for the API JWT, database, or another environment.

4. Start only the lab profile:

   ```bash
   docker compose --env-file infra/storage-lab/.env \
     -f infra/storage-lab/compose.yaml --profile storage-lab config
   docker compose --env-file infra/storage-lab/.env \
     -f infra/storage-lab/compose.yaml --profile storage-lab up -d
   ```

5. Use the bootstrap identity once to create the `dental-clinic-files` bucket, then configure the .NET API with only the runtime identity. Never use the bootstrap credential in the API.
6. Confirm service health and upload/download a non-sensitive test object using an S3 client configured for `http://127.0.0.1:8333`. Compare byte counts and independently compute SHA-256 before and after. Delete only synthetic test objects.

The Compose file requires an explicit image tag and the local S3 identity file. It does not publish master, volume, or filer ports to the host. SeaweedFS zero-configuration mode can permit open access; this lab therefore loads an explicit credential file and does not rely on ambient environment credentials. Do not change the S3 binding to `0.0.0.0` or forward it from a router.

## File identity and metadata model

The application must generate opaque UUIDs. Never put patient names, national IDs, diagnoses, or other PHI in bucket names, object keys, paths, or logs.

Suggested metadata fields in PostgreSQL (implementation still pending):

- `id` (UUID), `clinic_id` (tenant FK), `patient_id` (nullable FK), `created_by`;
- `object_key` (opaque, server-generated), `media_type`, `byte_length`;
- `sha256` (computed by the server while streaming), `upload_state`;
- `created_at`, `verified_at`, `scan_state`, `encryption_key_version`;
- optional DICOM metadata only when explicitly required and protected as clinical data.

Use a unique object key per logical upload, for example `objects/<clinic-uuid>/<file-uuid>`. Content-addressed deduplication across clinics is **disabled by default**: shared hashes can leak whether another clinic has a particular file and complicate deletion/retention boundaries. Any within-clinic deduplication requires a separate threat/privacy review.

## Required upload lifecycle

1. Authenticate the staff/device and resolve the clinic exclusively from the verified JWT/session; never accept a caller-supplied tenant ID as authority.
2. Authorize the requested patient/file relationship and create a metadata row in `pending` state.
3. Stream to a quarantine bucket/key with strict size, content-type, and request limits. Do not trust the filename or client MIME type.
4. Compute SHA-256 while streaming; do not decode, resize, transcode, or recompress the payload.
5. Run malware scanning (ClamAV or equivalent) before making the object available. Quarantine failures and record a metadata-only audit event.
6. Verify the stored object by reading it back and comparing byte length and SHA-256.
7. Mark the metadata row `available` only after all checks pass.
8. Serve access through an authorized API or short-lived, narrowly scoped presigned URL. Audit every grant and download.

Downloads must stream bytes without transformation and verify the expected length/hash where practical. Range requests should be supported for large radiographs and video files.

## Security and resilience gates before any real patient data

- TLS for every network hop; S3 gateway not publicly exposed directly.
- Envelope encryption with a KMS-backed per-environment key hierarchy; key rotation and recovery tested. Do not invent or hard-code keys in source control.
- Separate service identities and least-privilege bucket permissions.
- Clinic authorization checked in the API before issuing every upload/download capability.
- TUS/resumable upload with upload ownership, expiry, cleanup, and final checksum validation.
- ClamAV quarantine and failure handling.
- Independent off-host/off-site encrypted backups; object data and filer metadata both backed up consistently.
- Restore drills proving object bytes, metadata, tenant links, and keys can all be recovered.
- Multi-host deployment across failure domains, tested replication, monitoring, capacity alarms, and incident response.
- PostgreSQL migrations, RLS/tenant-isolation tests, audit review, and Mauritanian privacy/legal approval.

## Current implementation boundary

Implemented in this PR:
- isolated Compose lab topology for SeaweedFS master, three volume processes, filer, and S3 gateway;
- persistent named volumes and loopback-only S3 exposure;
- this architecture, lifecycle, and production-gate specification.

Not implemented or validated yet:
- no .NET storage adapter or upload/download API;
- no production credentials, TLS, KMS, TUS, ClamAV, or object-lock/retention workflow;
- no multi-host deployment or actual replication/failover test;
- no end-to-end backup/restore test;
- no real image/video/DICOM benchmark;
- no 100-million-object capacity proof.

Do not merge as a production-ready storage feature and do not upload real patient data. The next implementation PR must add the .NET S3 adapter, clinic-scoped metadata migrations and authorization tests, upload quarantine/scanning, and automated byte-for-byte integration tests against this isolated lab.

## .NET S3 adapter — first integration slice

The review branch now includes `backend/Dental.Api/Storage/SeaweedS3ObjectStore.cs` and an explicit SeaweedFS S3 identity file template:

- AWS SDK for .NET S3 client (AWSSDK.S3 4.1.2) with path-style addressing required by SeaweedFS.
- `infra/storage-lab/s3.json.example` separates a bucket-scoped bootstrap administrator from a runtime identity limited to bucket read/write/list; `s3.json` is ignored by Git and mounted read-only into the S3 gateway.
- The API runtime must use only the runtime credential, never the bootstrap identity.
- Explicit endpoint, region, access key, secret, bucket, and maximum single-object size configuration.
- HTTPS required for non-loopback endpoints. Plain HTTP can be enabled only by an explicit development setting and only when the host environment is Development.
- Object keys are constructed by the server as `clinics/{clinic UUID}/objects/{file UUID}`; callers cannot submit arbitrary object keys.
- Upload metadata includes the caller-computed SHA-256 digest; the API layer must calculate and verify this digest while streaming before promoting a file to available.
- Download returns a disposable response handle so the underlying S3 response/connection is deterministically closed.
- Delete, get, and put operations are cancellation-aware.

Enable only in a local Development environment until credentials and TLS are provisioned:

```dotenv
ObjectStorage__SeaweedS3__Enabled=true
ObjectStorage__SeaweedS3__ServiceUrl=http://127.0.0.1:8333
ObjectStorage__SeaweedS3__Region=us-east-1
ObjectStorage__SeaweedS3__AccessKey=<runtime-access-key-from-s3.json>
ObjectStorage__SeaweedS3__SecretKey=<runtime-secret-from-s3.json>
ObjectStorage__SeaweedS3__Bucket=dental-clinic-files
ObjectStorage__SeaweedS3__MaxObjectBytes=104857600
ObjectStorage__SeaweedS3__AllowInsecureHttp=true
```

Never commit these values. Production must use an HTTPS endpoint, secret manager/KMS-backed credentials, and `AllowInsecureHttp=false`.

The adapter is deliberately not exposed as an HTTP endpoint yet. Patient/clinic metadata persistence, authorization policies, upload state transitions, server-side streaming hash calculation, quarantine, ClamAV, and download audit must land before controllers expose it. The current adapter uses a single S3 PutObject request and is capped at 5 GiB; large/resumable uploads require multipart/TUS work and are not claimed complete.

Unit tests cover configuration validation, TLS rules, bucket-name restrictions, and size limits. The tests still need a successful CI run before this slice is considered verified.

## References

- SeaweedFS official repository and Docker Compose topology: https://github.com/seaweedfs/seaweedfs
- SeaweedFS production setup: https://github.com/seaweedfs/seaweedfs/wiki/Production-Setup
- SeaweedFS S3 credential and IAM configuration: https://github.com/seaweedfs/seaweedfs/wiki/S3-Configuration
- SeaweedFS REST/S3 API overview: https://github.com/seaweedfs/seaweedfs/blob/master/README.md
