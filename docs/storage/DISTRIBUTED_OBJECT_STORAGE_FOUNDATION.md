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
   CLAMAV_IMAGE=clamav/clamav:<PINNED_VERSION>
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

Metadata fields are implemented in the ClinicalFile entity and the idempotent SQL schema script; production application and RLS remain pending:

- `id` (UUID), `clinic_id` (tenant FK), `patient_id` (nullable FK), `created_by`;
- `object_key` (opaque, server-generated), `media_type`, `byte_length`;
- `sha256` (computed by the server while streaming), `upload_state`;
- `created_at`, `verified_at`, `scan_state`, `encryption_key_version`;
- optional DICOM metadata only when explicitly required and protected as clinical data.

Use a unique object key per logical upload. The current adapter writes `quarantine/clinics/<clinic-uuid>/<file-uuid>` and exposes an explicit promotion method to `objects/clinics/<clinic-uuid>/<file-uuid>` after a trusted scan. Content-addressed deduplication across clinics is **disabled by default**: shared hashes can leak whether another clinic has a particular file and complicate deletion/retention boundaries. Any within-clinic deduplication requires a separate threat/privacy review.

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
- isolated Compose lab topology for SeaweedFS master, three volume processes, filer, S3 gateway, and private-network ClamAV daemon;
- explicit bootstrap/runtime S3 identities and a git-ignored local credentials file;
- .NET S3 adapter with clinic/file UUID keys, quarantine namespace, explicit promotion operation, and cancellation-aware object lifecycle;
- tenant-filtered ClinicalFile metadata entity and idempotent PostgreSQL schema script;
- Development-only synthetic upload route that streams plaintext to a restricted temporary file, calculates SHA-256, validates file signatures, scans with ClamAV, encrypts with a per-file KMS-wrapped AES-256-GCM data key, and writes ciphertext to quarantine before integrity-verified promotion;
- clinic-scoped metadata listing; no endpoint returns quarantined object bytes;
- tenant-isolation unit test for ClinicalFile metadata;
- file-signature tests for PDF, JPEG, PNG and DICOM, including rejection of mismatched declared media types;
- ClamAV INSTREAM protocol tests for clean, infected, and unknown/error verdicts; the route rejects files above its explicit 20 MiB scan cap before accepting the body.
- AWS KMS envelope encryption: one AES-256-GCM data key per file, wrapped by KMS with clinic/file UUID encryption context; only ciphertext is uploaded to SeaweedFS, and the wrapped data key plus KMS key ID/algorithm are stored in clinic-scoped metadata.
- Authenticated decryption primitive with tenant/file-bound AAD and plaintext SHA-256 verification; no HTTP download/decryption endpoint is exposed.
- Plaintext upload temporary files are restricted to owner read/write on Unix; encryption/decryption temporary files receive the same Unix mode.

Not implemented or validated yet:
- CI has not produced a passing Backend/API run; do not infer compile/test success from commits.
- SQL migration has been authored but not applied against a real PostgreSQL test instance; RLS policy and database-role enforcement remain outstanding.
- no production uploads: the route is deliberately mapped only when ASP.NET is Development and DENTAL_DEMO_SCHEMA=true;
- ClamAV and KMS envelope-encryption code paths are implemented for the Development-only synthetic route, but no live ClamAV/KMS integration test or production security validation has passed;
- no TUS resumable upload, production TLS/secret-manager deployment, or retention workflow;
- no multi-host deployment or actual replication/failover test;
- no end-to-end backup/restore test, real DICOM benchmark, or 100-million-object capacity proof.

Do not merge as a production-ready storage feature and do not upload real patient data. Production endpoints must remain disabled until migration/RLS, malware scanning, encryption, resumable transfer, download authorization/audit, backup/restore, and independent security review are complete.

## KMS and offline-first deployment constraint

The current implementation uses AWS KMS as the envelope-key provider. Each file receives an independent 256-bit data key from `GenerateDataKey`; the plaintext data key exists only during the encryption/decryption operation and is zeroed afterward. KMS encryption context binds the wrapped key to the application, purpose, clinic UUID, and file UUID. AES-GCM additional authenticated data also binds the ciphertext to the clinic, file, and original plaintext SHA-256. The database stores only the wrapped data key, KMS key identifier, algorithm identifier, plaintext digest, and ciphertext digest/length.

**Important:** AWS KMS is a network service. This adapter does not provide an offline fallback and must not be described as supporting internet-disconnected uploads. For the product's offline-first requirement, production must either run a separately secured KMS-compatible service inside the clinic LAN (with high-availability, key backup, access control, and disaster-recovery design) or complete a reviewed local key-management architecture before enabling this path. Do not silently fall back to an unwrapped local key, environment variable, or hard-coded key. KMS key deletion/rotation and recovery procedures have not been tested.

The current AES-GCM implementation reads at most 20 MiB into memory per operation. Larger radiographs/video require a reviewed chunked-AEAD format and resumable encrypted upload, not a higher size setting.

## .NET S3 adapter and synthetic upload slice

- AWS SDK for .NET S3 client (AWSSDK.S3 4.1.2) with path-style addressing for SeaweedFS; AWS SDK KMS client (AWSSDK.KeyManagementService 4.1.2) uses the default workload credential chain.
- `infra/storage-lab/s3.json.example` separates a bucket-scoped bootstrap administrator from a runtime identity limited to bucket read/write/list; local `s3.json` is git-ignored and mounted read-only.
- The API runtime must use only the runtime credential, never the bootstrap identity.
- Explicit endpoint, region, credentials, bucket, and maximum object size validation. HTTPS is required outside loopback; an explicit HTTP exception is accepted only in Development.
- Object keys are generated by the server: `quarantine/clinics/{clinic UUID}/{file UUID}`; the adapter promotes only encrypted, scanned objects to `objects/clinics/{clinic UUID}/{file UUID}`.
- Upload requests require a UUID `Idempotency-Key`, known Content-Length, and an allowlisted declared media type. The body is streamed to a temporary file, SHA-256 is computed incrementally, and the file signature is checked against PDF/JPEG/PNG/DICOM before metadata persistence.
- The plaintext upload is streamed to ClamAV using the clamd INSTREAM protocol. A clean verdict triggers per-file AES-256-GCM encryption with a data key generated/wrapped by AWS KMS; only the encrypted file is uploaded to the quarantine prefix. The encrypted object is promoted, read back, and checked for byte count and ciphertext SHA-256 before recording `available` plus `VerifiedAt`; an infected verdict records `rejected`. Scanner, KMS, transport/protocol, or readback failures fail closed and do not leave the file available.
- The upload endpoint returns `202 Accepted` after a clean scan/promotion, or `422` for a detected malware verdict. The metadata listing returns no object bytes. There is deliberately no download endpoint.
- The route is exposed only when SeaweedFS, ClamAV, and KMS envelope encryption are configured, ASP.NET is Development, and `DENTAL_DEMO_SCHEMA=true`. Configure `ObjectStorage:KmsEnvelope:Enabled=true`, a KMS key ARN/alias and region, and grant the API workload only `kms:GenerateDataKey` and `kms:Decrypt` on that key. The AWS SDK default credential chain is used; never commit AWS access keys. For a local API process on the host, configure `ObjectStorage:ClamAv:Host=127.0.0.1` and port `3310`; Compose publishes clamd on loopback only. A future API container must use the private Docker service name instead and must not publish clamd publicly.
- Upload routes are mapped only in Development with `DENTAL_DEMO_SCHEMA=true`; never enable this experimental flow for real patient data.
- The adapter uses one S3 PutObject request and supports up to 5 GB at the object-store layer; the current Development upload endpoint deliberately caps each file at 20 MiB to stay below ClamAV's common default INSTREAM limit and the bounded in-memory AES-GCM implementation. TUS/multipart and larger-file streaming encryption are not implemented.

The metadata-only PostgreSQL addition is in `backend/Dental.Api/SqlMigrations/20261122_ClinicalFiles.sql`. Its conditional foreign-key block uses a named PostgreSQL dollar-quote delimiter and was statically checked after correcting a malformed delimiter discovered during review. It creates the ClinicId-scoped table, idempotency unique index, patient/time lookup index, positive version/length and SHA-256/state constraints, and clinic-aware foreign keys to Clinics, Patients (composite clinic/patient reference), and Staff (composite clinic/author reference), ensuring the recorded author belongs to the same clinic. It does not configure RLS or apply itself. Apply only through the controlled migration process after review; verify the EF model and schema against PostgreSQL before deployment.

The adapter and endpoint have not yet passed CI or a live SeaweedFS/PostgreSQL integration run. The S3 adapter's read operation now addresses only the clean `objects/` namespace; it cannot return bytes from `quarantine/`. Promotion checks for an existing clean object before copying, so a retry after an interrupted copy/delete can finish cleanup. No production readiness claim is made.

## References

- SeaweedFS official repository and Docker Compose topology: https://github.com/seaweedfs/seaweedfs
- SeaweedFS production setup: https://github.com/seaweedfs/seaweedfs/wiki/Production-Setup
- SeaweedFS S3 credential and IAM configuration: https://github.com/seaweedfs/seaweedfs/wiki/S3-Configuration
- SeaweedFS REST/S3 API overview: https://github.com/seaweedfs/seaweedfs/blob/master/README.md
