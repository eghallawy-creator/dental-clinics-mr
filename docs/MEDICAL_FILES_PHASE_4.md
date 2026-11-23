# Phase 4 — Secure medical files, resumable upload, KMS and restore

## Scope and implementation

This phase adds a private medical-file pipeline on top of the existing MedicalFiles metadata/RLS layer:

1. SeaweedFS S3 remains the durable object store. The API uses random object keys. TUS finalization streams from private staging into SeaweedFS; the direct multipart endpoint keeps one bounded 64 MiB payload in memory.
2. tus 1.0 resumable uploads are staged in a persistent, private directory outside wwwroot; they are not visible in MedicalFiles until finalization succeeds.
3. ClamAV scans the staged stream before any object is promoted to SeaweedFS. Scanner errors fail closed; the staged upload is retained for retry when the scanner is unavailable.
4. SeaweedFS S3 uses SSE-KMS backed by OpenBao Transit. The SeaweedFS process authenticates with a narrowly scoped AppRole, not the OpenBao root token.
5. A Restic acceptance test backs up and restores the SeaweedFS data volume, then verifies the restored encrypted object through S3 and, in the API workflow, through the existing medical-file download endpoint.

The uploaded SeaweedFS source archive was inspected for the weed mini S3 config loader and the OpenBao KMS provider. The lab uses the pinned image tag chrislusf/seaweedfs:4.54; the runtime workflow is the acceptance gate that proves the tag contains the required behavior.

## Resumable upload contract

Endpoint base:

    /api/v1/patients/{patientId}/medical-file-uploads

- POST creates an upload using Tus-Resumable: 1.0.0, Upload-Length and Upload-Metadata.
- PATCH appends a chunk at the exact Upload-Offset; application/offset+octet-stream is required.
- HEAD returns the authoritative server offset so a client can resume after a network interruption.
- DELETE terminates an abandoned partial upload.
- POST /{uploadId}/finalize with {"operationId":"..."} performs signature validation, ClamAV scanning, SHA-256 calculation, SSE-KMS object promotion and an RLS-protected metadata insert.

Metadata keys are clinicId, patientId, actorId, operationId, filename and contentType. The API checks these values against the authenticated user and route on every tus request. A clinic cannot inspect or resume another clinic's upload. The server checks file magic bytes and requires the filename extension to match the detected media type (PNG, JPEG, PDF or DICOM); client-supplied MIME types are not trusted.

This is signature validation, not full document sanitization: deep DICOM parsing/de-identification, EXIF removal, PDF active-content sanitization and image re-encoding are not implemented and remain production hardening items.

The current maximum file size remains **64 MiB**, matching the existing medical-file API contract. The tus server advertises creation, checksum, expiration and termination; it does not enable concatenation or deferred upload length. Chunk checksums use the protocol-required SHA-1 extension; the final stored file is independently hashed with SHA-256 and that digest is persisted in PostgreSQL.

The upload is not a medical record until finalization commits. An incomplete upload is never returned by the medical-file list endpoint. Finalization is idempotent using the tus upload ID plus the existing operation ID. The additive migration 20261122_medical_files_tus_upload_id.sql adds the upload identifier and a tenant-scoped unique index; existing rows remain null.

The Flutter client resumes by issuing HEAD and using the server's offset. A successful PATCH must return the exact expected Upload-Offset; a missing or malformed offset is treated as an error rather than guessed, preventing silent byte skipping.

### Staging storage requirements

The selected tus implementation is tusdotnet 2.12.0 using its built-in disk store and disk file-lock provider. The separate tusdotnet S3 adapter was not adopted because its EUPL terms are unsuitable for this proprietary product; final object writes use the project's own SeaweedFS S3 adapter.

- Configure MedicalStorage__TusStagingPath to a **persistent encrypted volume**, not a container's ephemeral filesystem.
- The path must be outside wwwroot; the API creates private Unix permissions (0700) on Linux.
- On Windows, set an explicit ACL for the API service account and enable BitLocker/device encryption on the volume.
- In production, set MedicalStorage__TusStagingVolumeEncrypted=true only after the operator verifies the underlying disk encryption. This setting is an attestation, not a cryptographic measurement.
- In the current deployment shape, run one API replica against the staging directory. Horizontal scale-out requires a shared persistent RWX filesystem with verified atomic file-lock semantics or a distributed tus lock provider; never point multiple replicas at unrelated local disks.
- Incomplete uploads expire after 24 hours. A hosted cleanup service removes expired incomplete uploads. Finalized or rejected staging files are deleted after their streams are closed.
- API upload throttles are partitioned by signed clinic and actor: 180 TUS requests/minute (enough for 1 MiB chunks) and 10 direct uploads/minute. These limits are in-process for the current single API replica, not a distributed quota. They are not storage quotas; configure filesystem capacity limits and alerts, implement per-clinic staging/object quotas, and enforce central limits before production scale-out.

## HTTPS and trusted reverse proxies

Medical upload, download and TUS endpoints reject plaintext HTTP outside Development. If TLS terminates at Caddy, Nginx or another reverse proxy, configure only the proxy's exact IP address in `ForwardedHeaders:KnownProxies`, for example:

    ForwardedHeaders__KnownProxies__0=10.0.0.10

The API accepts one forwarded hop and processes `X-Forwarded-For` and `X-Forwarded-Proto` only from those configured proxy IPs. An empty list means forwarded headers are ignored. Never trust all networks, arbitrary client-supplied forwarded headers, or a wildcard proxy range. The reverse proxy must overwrite these headers and the API must remain unreachable directly from untrusted networks.

## ClamAV behavior

The scanner sends zINSTREAM followed by a NUL command terminator, streams length-prefixed chunks and terminates the body with a four-byte zero length. It reads the response until the NUL terminator, **not until TCP disconnect**. ClamAV is a long-running daemon and can keep a connection open after sending the complete verdict. A truncated, malformed, timed-out or unavailable scanner response is an error and is never treated as clean.

The API workflow tests both the existing direct upload and tus finalization with the harmless EICAR test signature. The EICAR fixture is synthetic test data only; do not upload real patient files to the lab.

ClamAV TCP is not encrypted or authenticated by the daemon protocol. The lab binds it to loopback only. In production, keep it on a private container/network segment or use a protected local socket; do not expose port 3310 to untrusted networks.

## SSE-KMS and OpenBao key management

The lab provisions:

- OpenBao Transit mount and key dental-medical-files.
- AppRole seaweedfs-kms with a dedicated policy limited to encrypt, decrypt and read metadata for that one Transit key.
- A generated S3 identity and a generated AppRole role ID/secret ID.
- A private s3.json configuration mounted read-only into SeaweedFS. The file is owned by UID/GID 1000 (the SeaweedFS runtime user) and mode 0400. The OpenBao root token is not placed in that file or passed to the SeaweedFS process.

The lab's OpenBao -dev mode is **disposable and in-memory**. It is only for CI/local synthetic tests. The lab key enables `allow_plaintext_backup` solely so the smoke test can exercise the Transit backup/restore API; the backup contains plaintext key material and is kept in memory only. Do not enable this setting on production keys by default. Production should use a TLS-protected OpenBao deployment with HA Raft storage, audited access, a secret manager for AppRole delivery, and separately protected encrypted Raft snapshots/recovery material. Do not use a root token as the SeaweedFS credential. The lab S3 identity has broader bucket-creation rights for test setup; production API credentials must be restricted to the required bucket/object actions.

### Rotation

The lab uploads an object using SSE-KMS, rotates the Transit key, downloads the old object, then uploads and downloads a new object. It then retrieves a Transit backup in memory, advances the key again, restores the backup using the OpenBao restore API, and verifies that both pre- and post-first-rotation objects remain decryptable. The backup is never written to logs or CI artifacts. This tests the Transit key backup/restore API against a disposable synthetic OpenBao instance; it is not a substitute for production Raft snapshot, recovery-material or off-site backup testing.

This is the expected rotation behavior: new encryption uses the latest key version, while older versions must remain available for decrypt until all corresponding ciphertext has been rewrapped or retired.

Production rotation must be an operator-controlled change with a change record and a recovery test. Do not lower min_decryption_version, delete old key versions, or destroy the OpenBao key while any SeaweedFS object may still depend on it. Keep the OpenBao backup/recovery material separate from SeaweedFS object backups.

## Backup and restore

### Automated acceptance test

infra/seaweedfs-lab/restore_smoke.sh:

1. Uploads a synthetic SSE-KMS object and records its expected bytes and SHA-256.
2. Stops SeaweedFS to obtain a consistent single-node data-volume snapshot.
3. Uses the pinned Restic image to initialize a temporary encrypted repository and back up the complete /data volume.
4. Verifies the Restic repository, deletes/recreates the Docker volume and restores the snapshot.
5. Restarts SeaweedFS while keeping the disposable OpenBao process and Transit key alive.
6. Downloads the object through S3, verifies the SSE-KMS key ID and SHA-256, then deletes the fixture.

The Flutter client calculates SHA-256 before upload and sends it as authenticated TUS metadata; the API validates the 64-hex digest and compares it with the complete staged payload using a fixed-time comparison before antivirus scanning or object persistence. Malformed and mismatched hashes are rejected and the rejected staging resource is removed. The client distinguishes an integrity mismatch from an antivirus rejection.

The API smoke workflow uploads a synthetic PNG through the direct endpoint and JPEG, PDF and DICOM-signature fixtures through the authenticated TUS endpoint, recording metadata for two isolated clinics. The primary TUS fixture is padded beyond 2 MiB and transferred in three chunks using the Flutter client's 1 MiB chunk size. The API process is deliberately terminated after the first accepted TUS chunk and restarted with the same persistent staging path; a fresh HEAD request must recover the exact server offset before the remaining chunks are sent. A separate two-request finalization race must converge on one medical-file row and one idempotent replay. The smoke test also verifies malformed and incorrect SHA-256 metadata are rejected before a medical object is created. The finalized TUS objects are then included in the SeaweedFS restore check. After the SeaweedFS volume restore, scripts/verify_medical_restore.py downloads the direct PNG, TUS JPEG/PDF/DICOM fixtures and large TUS file through the API, compares bytes and SHA-256, and verifies that neither clinic can read the other's restored objects. PostgreSQL remains running during this test, so it validates object restoration plus API retrieval against existing metadata rows; it does **not** claim to test PostgreSQL disaster recovery or production OpenBao disaster recovery.

### Production restore sequence

For a multi-node SeaweedFS deployment, do not treat a single Docker volume copy as a complete cluster backup. Back up both file content and filer metadata at a coordinated recovery point. SeaweedFS provides metadata snapshots (fs.meta.save / fs.meta.load) and continuous data mirroring (weed filer.backup); use the supported cluster backup design for the deployed topology.

When using SeaweedFS filer.backup or filer.replicate to external sinks, configure the same KMS provider in SeaweedFS security.toml as well as the S3 API config. The S3 server reads KMS from its S3 config file, while filer backup/replication does not automatically load that file; without the separate [kms] configuration, SSE-KMS objects may not be decryptable by the backup process. Use the same AppRole identity and Transit key, delivered from the production secret manager, and never place a root token in security.toml.

Example production security.toml KMS section (values are secret-manager templates, not literal credentials):

~~~toml
[kms]
default_provider = "openbao"

[kms.providers.openbao]
type = "openbao"
address = "https://openbao.internal:8200"
role_id = "<secret-manager-injected-role-id>"
secret_id = "<secret-manager-injected-secret-id>"
transit_path = "transit"
request_timeout = 15
~~~

Recommended coordinated recovery order:

1. Stop or freeze new medical-file writes and record the recovery point.
2. Restore OpenBao first and verify the Transit key can decrypt a known test object. Restore its Raft snapshot and recovery material using the OpenBao recovery procedure.
3. Restore SeaweedFS volume data and filer metadata from the matching recovery point.
4. Restore PostgreSQL with pgBackRest to the corresponding recovery point.
5. Start the API, verify RLS, and download a sample from each clinic. Compare stored SHA-256 values with the object bytes.
6. Verify audit records, tenant boundaries, and a fresh SSE-KMS upload before reopening writes.

Never restore object bytes without the matching KMS key versions. Never restore database rows that point to missing objects. Keep Restic repository credentials and OpenBao recovery material outside the SeaweedFS cluster.

## Run the synthetic lab

From the repository root:

~~~bash
python3 infra/seaweedfs-lab/init.py --image chrislusf/seaweedfs:4.54
python3 -m unittest discover -s infra/seaweedfs-lab -p 'test_*.py' -v
docker compose --env-file infra/seaweedfs-lab/.env -f infra/seaweedfs-lab/compose.yaml up -d seaweedfs clamav
~~~

Then, with the generated lab environment loaded:

~~~bash
set -a
. infra/seaweedfs-lab/.env
set +a
export OPENBAO_ADDR=http://127.0.0.1:8200
export S3_ENDPOINT=http://127.0.0.1:8333
export S3_BUCKET=dental-synthetic-lab
python3 -m pip install boto3
python3 infra/seaweedfs-lab/smoke_s3.py
bash infra/seaweedfs-lab/restore_smoke.sh
docker compose --env-file infra/seaweedfs-lab/.env -f infra/seaweedfs-lab/compose.yaml down -v
~~~

The full API workflow additionally applies the PostgreSQL migrations, starts ClamAV/OpenBao/SeaweedFS, runs the HTTP/RLS tests, tests tus resume and cross-clinic denial, exercises the antivirus rejection path, and verifies an API download after the Restic restore.

## Acceptance gates and remaining operational work

- GitHub Actions must pass for both api-smoke.yml and seaweedfs-lab-ci.yml. The API smoke suite covers TUS checksum mismatch (460), stale offset (409), invalid PATCH media type (415), oversize uploads (413), incomplete finalization (409), direct/TUS filename-signature mismatch (415), cross-clinic access and ClamAV EICAR rejection. Flutter unit tests cover missing, malformed and unexpected Upload-Offset responses. A code change or a configured workflow is not proof of a passing runtime test.
- Before production, replace OpenBao dev mode with HA Raft + TLS and validate key snapshot recovery.
- Before production, implement and test per-clinic staging/object quotas, concurrent-upload limits and low-disk alerts; request throttling alone does not prevent an authenticated clinic from exhausting shared storage.
- Before horizontal API scale-out, implement and test shared durable tus staging and distributed file locking.
- Before production, configure SeaweedFS multi-node metadata/data backup and execute a coordinated PostgreSQL + SeaweedFS + OpenBao disaster-recovery exercise.
- Confirm the deployed SeaweedFS image digest, not only its tag, and keep it pinned in production.


## Production least-privilege reference templates

The following examples are placeholders, not deployable credentials:

- infra/seaweedfs-lab/production/openbao-policy.hcl grants the SeaweedFS KMS provider only read access to the named Transit key metadata and update access to that key's encrypt/decrypt endpoints.
- infra/seaweedfs-lab/production/s3-config.production.example.json separates the S3 object identity from the KMS AppRole. The S3 identity is restricted to Read/Write on the medical-files bucket; it is not granted Admin, bucket creation or broad List/Tagging permissions.

Production deployment rules:

1. Keep the API S3 access key/secret and the SeaweedFS KMS AppRole role_id/secret_id as separate identities, each delivered by the production secret manager.
2. Use HTTPS for the OpenBao address, pin a trusted CA certificate, and keep the SeaweedFS S3 endpoint private. Never place the OpenBao root token in s3.json or security.toml.
3. Confirm the exact SeaweedFS image digest and the OpenBao provider's AppRole token renewal/reload behavior for that pinned version. Do not assume the provider automatically renews a short-lived token; define and test a controlled credential refresh/restart procedure before expiry.
4. Validate the S3 identity's exact required actions against the deployed API operations. Add only a specific bucket action if a tested operation requires it; do not grant Admin as a workaround.
5. Test old-object decryption after Transit key rotation and a full OpenBao key/snapshot recovery before any production data is written.

These templates improve least-privilege design but do not constitute a production KMS deployment or key-recovery test.


