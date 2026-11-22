# Medical file storage — Tus, SeaweedFS SSE-KMS and restore lab

> **Synthetic-only engineering prototype. Do not upload real patient photographs, radiographs, identities, clinical records or documents. This branch is not approved for production or clinical use.**

## Implemented in this branch

- ASP.NET Core is the only component that talks to the private SeaweedFS S3 endpoint. Flutter/web clients receive neither S3 credentials nor bucket/object keys or presigned URLs.
- MedicalFiles metadata is tenant-scoped in PostgreSQL. Patient and prescriber references use clinic-composite foreign keys; the table has a FORCE-RLS policy and a startup-guard requirement.
- Direct upload, metadata listing and download are API-mediated. Download checks clinic/patient ownership, verifies content length and SHA-256, and returns no-store, nosniff and no-cache headers.
- Resumable upload uses TusDotNet with a 64 MiB maximum, server-side upload IDs, strict metadata validation, clinic/actor/patient binding, offset/checksum handling and 24-hour incomplete-upload expiry.
- A Tus upload is not promoted to MedicalFiles until finalization verifies the complete payload, ClamAV returns clean, the server writes the object to S3, and the PostgreSQL transaction commits. Operation IDs and Tus upload IDs make finalization idempotent.
- ClamAV is fail-closed: infected content is rejected before object persistence; unavailable, timed-out or malformed scanner responses do not become accepted files.
- The object-store client supports SSE-S3 and SSE-KMS. In KMS mode, it sends the configured key ID and verifies the encryption mode/key ID returned by SeaweedFS on PUT and GET.
- The synthetic lab configures SeaweedFS SSE-KMS through an OpenBao Transit key and a restricted AppRole. Its smoke test verifies S3 PUT/HEAD/GET, rotates the Transit key, proves older ciphertext remains decryptable, and verifies new writes use the rotated key.
- The API smoke workflow exercises Tus create, split upload, resume via HEAD offset, cross-clinic denial, finalization, idempotent retry, clean-file download, incomplete upload termination, and EICAR rejection.
- A Restic lab drill backs up the SeaweedFS data volume, replaces the disposable lab volume, restores it, and verifies the KMS-encrypted object bytes and SHA-256. The API-level restore check separately proves that the still-running PostgreSQL metadata record resolves to the restored object.

## Local synthetic lab

Prerequisites: Docker Compose, Python 3, pip, .NET 10 SDK and PostgreSQL 17. Use synthetic data only.

Generate local throwaway credentials and start the lab:

```bash
python3 infra/seaweedfs-lab/init.py --image chrislusf/seaweedfs:4.54
docker compose --env-file infra/seaweedfs-lab/.env -f infra/seaweedfs-lab/compose.yaml up -d
python3 -m pip install boto3
set -a
. infra/seaweedfs-lab/.env
set +a
export S3_ENDPOINT=http://127.0.0.1:8333
export S3_BUCKET=dental-synthetic-lab
python3 infra/seaweedfs-lab/smoke_s3.py
```

For the API, configure the synthetic S3 credentials and KMS mode from the generated .env:

```bash
export MedicalStorage__Enabled=true
export MedicalStorage__Endpoint=http://127.0.0.1:8333
export MedicalStorage__Region=us-east-1
export MedicalStorage__Bucket=dental-synthetic-lab
export MedicalStorage__AccessKey="$DENTAL_S3_ACCESS_KEY"
export MedicalStorage__SecretKey="$DENTAL_S3_SECRET_KEY"
export MedicalStorage__EncryptionMode=SSE-KMS
export MedicalStorage__KmsKeyId=dental-medical-files
export MedicalStorage__TusStagingPath=/tmp/dental-medical-tus-staging
# Development-only disposable lab setting. Production must use a verified encrypted mount.
export MedicalStorage__TusStagingVolumeEncrypted=false
export MedicalFileScanner__Host=127.0.0.1
export MedicalFileScanner__Port=3310
export MedicalFileScanner__ConnectTimeoutSeconds=5
export MedicalFileScanner__ScanTimeoutSeconds=180
dotnet run --project backend/Dental.Api
```

The local .env is created exclusively with mode 0600 on POSIX. It contains a disposable OpenBao dev root token and S3 lab credentials. Never commit it, copy it to a phone, or paste it into logs/support messages. Ports 8333 (S3), 8200 (OpenBao) and 3310 (ClamAV) bind to loopback only. OpenBao dev mode and the lab S3 identity are not production configurations.

The destructive Restic restore drill is guarded. It requires an explicit DENTAL_SEAWEEDFS_RESTORE_CONFIRM=SYNTHETIC_ONLY, accepts only the named lab volume, and checks Docker Compose volume labels before replacing it:

```bash
DENTAL_SEAWEEDFS_RESTORE_CONFIRM=SYNTHETIC_ONLY bash infra/seaweedfs-lab/restore_smoke.sh
```

Do not set this confirmation for any non-disposable volume. The CI workflows set it only for their isolated synthetic Compose project.

## CI acceptance coverage

- .github/workflows/api-smoke.yml: PostgreSQL 17 + .NET API + two synthetic clinics + RLS smoke + OpenBao/SeaweedFS SSE-KMS + ClamAV + Tus HTTP integration + Restic file restore + post-restore API download/hash check.
- .github/workflows/seaweedfs-lab-ci.yml: static lab configuration tests, authenticated SSE-KMS round-trip, OpenBao key rotation and disposable SeaweedFS volume restore.
- The tests are committed but have not been executed successfully in this repository because recent GitHub-hosted jobs are rejected before runner assignment (runner_id=0, no steps, BlobNotFound). This is not a passing CI result; restore the Actions runner/account capability and rerun the workflows before approval.

## Production requirements — not yet configured

1. KMS/key custody: deploy OpenBao/Vault or a supported external KMS in HA mode with TLS, protected initialization/unseal/recovery material, separately protected snapshots, audit logging, key rotation and an actual recovery drill. The lab's OpenBao dev mode and root token are disposable only.
2. S3 identity: replace the lab identity with a production service account scoped to the exact bucket and required object operations; remove broad Admin rights. Deny public bucket access and restrict network ingress/egress.
3. Encryption: use SSE-KMS with a production key and test old-object decryption after rotation. The Tus staging directory must reside on a verified encrypted persistent volume (LUKS/BitLocker/cloud disk encryption); the configuration boolean is an operator assertion, not an automatic cryptographic measurement.
4. Transport/network: HTTPS outside Development, trusted reverse-proxy forwarded headers, private SeaweedFS/KMS/ClamAV networks, and no public S3 or ClamAV ports.
5. Durability: multi-node SeaweedFS/failure-domain design, monitoring/capacity limits, independent off-site Restic storage, and tested restore of PostgreSQL metadata together with object bytes. The current restore drill restores only the synthetic SeaweedFS volume while PostgreSQL remains online.
6. Application hardening: per-clinic/user upload quotas and rate limits, orphan reconciliation/outbox, retention/deletion/legal-hold policy, immutable audit archive, malware-signature update monitoring, PDF/DICOM parsing and sanitization, EXIF stripping and DICOM de-identification.
7. Offline clients: encrypted local attachment cache, bounded downloads, sync conflict/retry semantics and key-loss recovery.
8. Acceptance: two-clinic real-PostgreSQL isolation tests, interrupted uploads, duplicate finalization, concurrent uploads, scanner outage/infection, KMS outage/rotation, host loss and full metadata+object restore. Complete independent security, privacy and Mauritanian legal/clinical review before real patient data is allowed.

## Known limitations

- No production host, external KMS account, production bucket, TLS certificate, managed secret delivery or off-site restore target is configured.
- No production retention/deletion or legal-hold API, per-clinic quota, orphan reconciliation worker, or encrypted offline attachment cache is implemented.
- The API does not claim to sanitize all PDF/DICOM metadata or provide a clinical image-viewer workflow.
- A clean CI run is necessary but is not a security certification or clinical deployment approval.