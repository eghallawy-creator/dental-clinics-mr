# SeaweedFS medical object storage — isolated **synthetic-only** laboratory

> **NOT integrated into patient APIs. NOT a production EHR. Do not upload real patient photos, radiographs, identities or records.** No merge to `main` without owner approval.

## Uploaded source reviewed (2026-11-22)

User supplied `seaweedfs 2.zip`, an upstream `seaweedfs-HEAD/` source snapshot with 5,489 ZIP entries (~188 MB uncompressed). Its root LICENSE is Apache-2.0. Uploaded ZIP SHA-256: `c66d525b2e304871611eb0e033696787a619d12f5580e06a25904221106fc31b`. The archive itself has no authenticated git commit identifier, so the exact revision/provenance is **not independently attested**. Refer to upstream: https://github.com/seaweedfs/seaweedfs . Do not vendor the entire source tree into the dental API. Preserve upstream license/NOTICE and dependency notices when redistributing binaries or modified components.

Source features inspected: `weed mini`, S3 credentials and bucket initialization through `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, and `S3_BUCKET`; S3 gateway configuration; server-side encryption and IAM code paths. **Availability of these features does not mean encryption is enabled in this lab.**

## Isolated development lab

Prerequisites: Docker Compose, Python 3, and a reviewed, pinned `chrislusf/seaweedfs` release image (do not use `:latest`). Verify the image provenance and release version before use. No credentials are checked in.

```bash
cd infra/seaweedfs-lab
python3 init.py --image chrislusf/seaweedfs:<VERIFIED_VERSION>
docker compose --env-file .env up -d
```

Use `http://127.0.0.1:8333` as a **local-only, HTTP S3 endpoint for generated FAKE objects**. The generated `.env` has local-only credentials and is Git-ignored; never send it to a browser/mobile client. For an AWS CLI smoke test, load the credentials privately from the local `.env` (not into a shell history or command-line arguments), then use `aws --endpoint-url http://127.0.0.1:8333 s3api list-buckets`. The dedicated CI runtime job starts the version-pinned SeaweedFS image and performs an authenticated bucket check plus synthetic put/get/delete round-trip. This validates the lab path only; it does not certify production encryption, tenant authorization or deployment.

Only port 8333 is published to host loopback. No administrative, filer or master port is published. This is a **single-node local lab**, not encrypted medical storage, not a backup, not LAN access, and not a production security model. The Docker container environment is inspectable by local administrators.

## Intended production path (not yet implemented)

1. Backend-only S3 client with **no direct Flutter/React storage credentials** and a private bucket; randomized opaque object keys of the form `{clinicGuid}/{fileGuid}` generated exclusively by the trusted backend. Never use filenames as object keys.
2. On each upload/read/delete, validate current authenticated staff status, role, claimed signed `clinic_id`, explicit patient membership in that clinic, MIME/magic bytes, maximum size, and access scope; log metadata-only audit events. Never trust caller-provided clinic IDs, bucket names or paths. A signed URL alone is not an authorization strategy.
3. Dedicated `MedicalAttachment` metadata with `ClinicId`, `PatientId`, object ID, hash, non-sensitive MIME/size/status and retention fields. Introduce a proper EF migration, Finbuckle tenant filter, and real PostgreSQL RLS policy; update `RlsStartupGuard.RequiredTables` and test both foreign-key and direct-SQL cross-tenant denial. Do **not** insert another clinic-owned table while PR #28 / PR #31 RLS compatibility is unsettled.
4. Authenticated encryption at rest with managed key rotation, TLS in transit, content scanning/quarantine, controlled downloads, idempotent upload completion, object integrity verification, retention/legal-delete rules, and metadata/object transactional reconciliation (staged upload + finalize + garbage collection).
5. Encrypted backups of **both** PostgreSQL metadata and object bytes; point-in-time consistency, repeated recovery drills, monitoring and storage quotas. Device-side encrypted offline attachment caching and conflicts remain a separate PowerSync/Flutter workstream.
6. Independent red-team, privacy/legal and clinical security review before any real files. Never promote this prototype into production just because its CI is green.

## Review/acceptance checklist

- [ ] Local image release verified and pinned by digest
- [x] CI S3 bucket and synthetic put/get/delete round-trip verified
- [ ] API server-to-S3 private transport and independent keys
- [ ] Two-clinic authorization tests (including guessed file IDs, stale/revoked staff, cross-patient access)
- [ ] RLS policy and startup guard verified on **real** PostgreSQL
- [ ] Encryption keys, rotation, TLS and threat model reviewed
- [ ] Crash/retry/orphan consistency and size/malware limits tested
- [ ] Backup of encrypted objects plus database restored successfully
- [ ] Independent approval before `main` merge and all clinical use
