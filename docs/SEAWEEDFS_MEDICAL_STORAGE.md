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
- A transaction compensation hook is registered before the S3 PUT so ambiguous network failures are also followed by a best-effort delete; it removes the object if the metadata transaction returns an error or fails to commit. A process/power loss between object upload and DB commit can still leave an orphan; a durable reconciliation worker is not implemented.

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
- Upload sends the bounded payload to ClamAV using the clamd INSTREAM protocol before writing the object to SeaweedFS. An infected verdict returns 422; unavailable, timed-out or malformed scanner responses fail closed with 503. Protocol tests use a local simulated clamd peer and check framing, clean/infected/error responses and timeouts. A real ClamAV engine/signature-database end-to-end test remains required. This does not replace deep format validation, PDF sanitization, EXIF stripping or DICOM de-identification.
- The API currently has no reviewed deletion/retention endpoint, quota management, background orphan reconciliation, immutable audit archive or encrypted offline file cache. The isolated paired backup drill verifies a generated file against restored PostgreSQL metadata; live SeaweedFS export and production write fencing remain open (see `infra/backup/CONSISTENCY.md`).
- PostgreSQL migration `20261122_medical_files_rls.sql` must be applied after the base tenant-isolation migration; the startup guard checks `MedicalFiles` protection. The combined EF migration set includes medical-file metadata. Review the current migration runbook rather than independently applying divergent historical branch migrations.
- This work is integrated for review with the clinic/subscription RLS changes. Merging into `main` and clinical deployment still require the owner's explicit approval and the release gates below.

## Acceptance gates still required

- [x] Local SeaweedFS 4.54 native runtime: authenticated S3 put/head/get/delete with SSE-S3 AES256
- [x] Local encrypted Restic 0.20.0 S3 backup/read-data check/restore/hash comparison against SeaweedFS
- [ ] Review remote GitHub Actions results, PostgreSQL RLS integration and real ClamAV runtime results
- [ ] Verify two-clinic upload/list/download and guessed-ID denial against real PostgreSQL
- [ ] Review S3 service account policy, private bucket policy, TLS and network isolation
- [ ] External KMS/secret manager, key rotation and recovery drill
- [ ] Execute real ClamAV clean/infected end-to-end tests with a current signature database
- [ ] Safe PDF/DICOM parsing and metadata sanitization
- [ ] Durable upload/finalize/outbox/orphan-reconciliation workflow
- [x] Isolated paired database/file backup and restore with matching hashes (generated fixture only)
- [ ] Live SeaweedFS object export, production maintenance fence and clean-host off-site restore
- [ ] Retention, legal hold, deletion and audit policy
- [ ] Encrypted offline device cache and sync-conflict handling
- [ ] Independent penetration test, Mauritania privacy/legal review and explicit owner approval

A green CI run is necessary but is not clinical or production security certification.


The backend verifies that S3 confirms `AES256` on both object creation and retrieval; an object without that confirmation is rejected. Server-generated object keys are constrained to the exact `medical-files/{32 lowercase hex}` format for PUT/GET/DELETE. Temporary download buffers are cleared after the response completes.

Rollback compensation deletes uncommitted objects on known transaction failures.
When the COMMIT response is lost, the API preserves the object because metadata may
have committed; it logs a reconciliation requirement and releases memory buffers.
A durable reconciliation worker is still required to resolve these cases and
process crashes safely.

Resumable tusdotnet uploads are **not implemented**. The current upload route
requires the complete bounded binary body. A production resumable implementation
must preserve clinic/device authorization on every PATCH/HEAD/finalize operation,
protect temporary bytes at rest, enforce quotas/offsets/expiry, and scan before
publishing metadata. Directly exposing SeaweedFS's filer/TUS endpoint would bypass
these controls and is not part of the supported API.
