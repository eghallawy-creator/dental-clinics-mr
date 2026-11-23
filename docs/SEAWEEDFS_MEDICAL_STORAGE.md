# Phase 4 implementation update (2026-11-22)

The current implementation and runbook are in [MEDICAL_FILES_PHASE_4.md](MEDICAL_FILES_PHASE_4.md). That document supersedes the earlier SSE-S3-only prototype notes below for resumable uploads, OpenBao Transit SSE-KMS, ClamAV streaming, key rotation and Restic restore acceptance.

Production baseline is now SSE-KMS with an OpenBao Transit key and AppRole; SSE-S3 is a development compatibility mode only. tus staging must use a persistent encrypted volume outside wwwroot. The OpenBao dev-mode Compose stack is disposable CI/local synthetic infrastructure, not production key custody. Do not upload real patient records to the synthetic lab.

---

# SeaweedFS medical file storage — review branch prototype

> **Synthetic-only development prototype. Do not upload real patient photographs, radiographs, identities, clinical records or documents. No production use is approved.**

## Source and licensing

The user-provided `seaweedfs 2.zip` contains 5,489 ZIP entries (~188 MB uncompressed), root license Apache-2.0, SHA-256:
`c66d525b2e304871611eb0e033696787a619d12f5580e06a25904221106fc31b`.
The archive has no authenticated Git commit SHA, so the precise source revision cannot be attested from the ZIP alone. The official SeaweedFS upstream release `4.54` was separately checked for the `weed mini` flags used in the lab. This tag is pinned in CI, but production deployment should pin and verify the OCI image digest, not rely on a mutable tag. Preserve upstream LICENSE/NOTICE and dependency notices when redistributing binaries or modified components.

The source snapshot's `weed/command/mini.go` exposes `-s3.encryptVolumeData`, `-s3.iam`, `-admin.ui`, `-master.telemetry`, and `WEED_S3_SSE_KEK` / `WEED_S3_SSE_KEK_PASSPHRASE`. Mini mode can generate development KEK secrets under its data folder; this lab supplies those secrets from a separate ignored local `.env` so they are not generated inside the SeaweedFS data volume. The local `.env` is still only a development convenience, not a production secret manager.

## What is implemented on the stacked review branch

- SeaweedFS S3 is called only by the ASP.NET Core backend. Flutter/web clients never receive S3 credentials, bucket names, object keys or presigned URLs.
- `MedicalFiles` metadata is stored in PostgreSQL with the Finbuckle tenant filter, composite patient/staff foreign keys, unique per-clinic operation IDs, a FORCE-RLS policy and an RLS startup-guard requirement.
- Upload route: `POST /api/v1/patients/{patientId}/medical-files`. It expects a raw binary request body, `X-Operation-Id`, `X-File-Name` and a matching `Content-Type`. Max size: 64 MiB. Accepted signatures: PNG, JPEG, PDF and DICOM (DICM preamble).
- List route: `GET /api/v1/patients/{patientId}/medical-files`. It returns metadata only and never returns object keys. List/upload/download responses are marked `Cache-Control: no-store`.
- Download route: `GET /api/v1/patients/{patientId}/medical-files/{fileId}`. It checks tenant+patient metadata before object access, verifies byte length and SHA-256, and sends `no-store` / `nosniff` headers.
- Upload requests ask S3 for SSE-S3 AES256, and the API refuses the write/read path unless SeaweedFS confirms AES256 in the S3 response. Upload payload buffers are zeroed after scanning/storage on every return path. The lab supplies a KEK and wrapping passphrase; CI runs a synthetic put/head/get/delete round-trip and checks the S3 encryption response. The dedicated runtime workflow starts the pinned SeaweedFS 4.54 image and performs an authenticated bucket check plus synthetic put/head/get/delete.
- A transaction compensation hook is registered before the S3 PUT. It removes the object on definite pre-commit failure and known PostgreSQL serialization/deadlock aborts. If a generic connection/commit failure leaves the commit outcome ambiguous, the object is retained rather than risk deleting a committed medical file. A process/power loss between object upload and DB commit can still leave an orphan; a durable reconciliation worker is not implemented.

## Local synthetic lab

Prerequisites: Docker Compose, Python 3 and pip. From the repository root:

```bash
cd infra/seaweedfs-lab
python3 -m pip install boto3
python3 init.py --image chrislusf/seaweedfs:4.54
docker compose --env-file .env up -d
set -a
. ./.env
set +a
export S3_ENDPOINT=http://127.0.0.1:8333
export S3_BUCKET=dental-synthetic-lab
python3 smoke_s3.py
# Leave this terminal running while the API uses the lab.

# In a second terminal, from the repository root:
set -a
. infra/seaweedfs-lab/.env
set +a
export MedicalStorage__Enabled=true
export MedicalStorage__Endpoint=http://127.0.0.1:8333
export MedicalStorage__Region=us-east-1
export MedicalStorage__Bucket=dental-synthetic-lab
export MedicalStorage__AccessKey="$DENTAL_S3_ACCESS_KEY"
export MedicalStorage__SecretKey="$DENTAL_S3_SECRET_KEY"
export MedicalFileScanner__Host=127.0.0.1
export MedicalFileScanner__Port=3310
export MedicalFileScanner__ConnectTimeoutSeconds=5
export MedicalFileScanner__ScanTimeoutSeconds=180
dotnet run --project backend/Dental.Api

# After stopping the API, return to the first terminal:
# docker compose --env-file .env down -v
```

The `.env` is created with mode 0600 on POSIX and is Git-ignored. It contains S3 credentials plus SSE-S3 KEK secrets. Keep it private and never copy it to the app, phone, screenshots or support logs. The only published ports are S3 (`127.0.0.1:8333`) and ClamAV (`127.0.0.1:3310`), both loopback-only. Admin UI and WebDAV are disabled; Iceberg/Lance listeners are disabled; IAM write operations remain read-only in this single-node lab. Telemetry is explicitly disabled. The local S3 endpoint uses HTTP only because it is loopback development; production must use TLS.

ClamAV is configured with `StreamMaxLength=80M`, `MaxFileSize=80M`, `MaxScanSize=128M`, `ReadTimeout=180`, `MaxThreads=2`, `MaxQueue=4` and `ConcurrentDatabaseReload=no` so the scanner can accept the API's 64 MiB maximum while avoiding ClamAV's temporary double-engine memory peak during signature reloads. Reloads may pause scans briefly; the API fails closed while the scanner is unavailable. ClamAV's sample configuration has a lower default stream cap, so keep these values aligned with the API upload limit. The API uses a 5-second TCP connection deadline and a separate 180-second total scan deadline. The ClamAV TCP protocol is unencrypted; never expose port 3310 to a LAN or the public internet. For production, place the scanner on a private service network or use a protected local socket/proxy. ClamAV recommends at least 3 GiB RAM and prefers 4 GiB; size the host/container accordingly.

## Release and security limitations

- This is a one-node lab, not highly available storage or a backup.
- SSE-S3 is requested and tested in the lab, but production KEK custody must move to a managed secret/KMS system with tested rotation and independently protected recovery copies. Losing the KEK can make encrypted objects unrecoverable.
- Production S3 credentials must be a restricted service identity limited to the intended bucket and object read/write operations; do not use an administrator credential. Bucket policy must deny public access.
- HTTPS is required outside Development. No public bucket, direct mobile storage credentials or unbounded presigned URLs.
- Upload sends the bounded payload to ClamAV using the clamd INSTREAM protocol before writing the object to SeaweedFS. An infected verdict returns 422; unavailable, timed-out or malformed scanner responses fail closed with 503. The CI smoke script includes the harmless EICAR test signature and verifies rejection before persistence. Runtime CI has not executed yet because GitHub Actions runners are not being allocated. This does not replace deep format validation, PDF sanitization, EXIF stripping or DICOM de-identification.
- The API currently has no reviewed deletion/retention endpoint, quota management, background orphan reconciliation, immutable audit archive, encrypted offline file cache, or tested backup/restore of both PostgreSQL metadata and object bytes.
- PostgreSQL migration `20261122_medical_files_rls.sql` must be applied after `20261121_postgres_rls_tenant_isolation.sql`; the startup guard refuses to run if `MedicalFiles` lacks its dental_app/dental_migrator permissive clinic policy plus a restrictive PUBLIC tenant floor.
- This work is stacked on the draft RLS/PowerSync foundation and SeaweedFS lab branches. PR #28 was closed without merge; subscription-table RLS and plan-entitlement integration remain outside this stack. Do not merge this stack into `main` until all CI checks, related RLS work and owner approval are complete.

## Acceptance gates still required

- [ ] Review all CI results including PostgreSQL RLS and SeaweedFS SSE-S3 runtime round-trip
- [ ] Verify two-clinic upload/list/download and guessed-ID denial against real PostgreSQL
- [ ] Review S3 service account policy, private bucket policy, TLS and network isolation
- [ ] External KMS/secret manager, key rotation and recovery drill
- [ ] Execute ClamAV clean/infected end-to-end tests in GitHub Actions (code and EICAR fixture added; runner allocation currently blocked)
- [ ] Safe PDF/DICOM parsing and metadata sanitization
- [ ] Durable upload/finalize/outbox/orphan-reconciliation workflow
- [ ] Object+database backup consistency and full restore rehearsal
- [ ] Retention, legal hold, deletion and audit policy
- [ ] Encrypted offline device cache and sync-conflict handling
- [ ] Independent penetration test, Mauritania privacy/legal review and explicit owner approval

A green CI run is necessary but is not clinical or production security certification.


The backend verifies that S3 confirms `AES256` on both object creation and retrieval; an object without that confirmation is rejected. Server-generated object keys are constrained to the exact `medical-files/{32 lowercase hex}` format for PUT/GET/DELETE. Temporary download buffers are cleared after the response completes.
