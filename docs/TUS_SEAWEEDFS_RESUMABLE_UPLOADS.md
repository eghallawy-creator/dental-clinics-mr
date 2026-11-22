# Resumable medical uploads: tusdotnet + SeaweedFS design

> Status: design gate only. Synthetic data only. This document does not enable resumable uploads or approve production use.

## Source review

The supplied `all-projects(5).zip` contains `all/tusdotnet/README.md` and the tusdotnet source tree. Its README describes tus 1.0.0 support, including creation, checksum, expiration, termination and concatenation extensions, and a customizable data-store interface. It lists `TusDiskStore` as the built-in store and `tusdotnet.Storage.S3` as a community adapter. The archived project targets .NET Framework/.NET Standard/.NET 6; this snapshot does not prove that this exact source is a supported or security-reviewed .NET 10 dependency. Pin and verify a maintained NuGet release and compatibility before use. Do not copy the archive wholesale.

## Existing API boundary

PR #42 currently exposes authenticated patient-scoped list/upload/download routes. Upload accepts a raw request body, caps it at 64 MiB, validates PNG/JPEG/PDF/DICOM signatures, requires an operation ID, runs ClamAV fail-closed, writes an SSE-S3 object and records PostgreSQL metadata with clinic RLS. The current endpoint is not resumable. Keep these completed-file routes as the only way to list/download a medical file; tus partial uploads must not appear in that list.

## Required architecture

1. Add an authenticated tus endpoint under a versioned path, e.g. `/api/v1/patients/{patientId}/medical-file-uploads`. Authenticate every POST/HEAD/PATCH/DELETE request. Derive clinic, actor and patient authorization exclusively from the verified server-side principal and PostgreSQL; never trust client-supplied clinic IDs or role claims in tus metadata.
2. At upload creation, persist an upload-session row in PostgreSQL containing an opaque random upload ID, clinic ID, patient ID, actor ID, expected length (or deferred-length policy), expiry, state, checksum policy, and an idempotency token. Add FORCE RLS and composite clinic/patient/actor foreign keys. Metadata supplied by the client is untrusted and must be allow-listed.
3. Use durable, concurrency-safe storage. The tusdotnet README lists a community S3 store, but it must be independently reviewed for S3 multipart semantics, resumable offset durability, locking, expiration, checksum support and cleanup before adoption. Otherwise implement an ITusStore adapter backed by SeaweedFS S3 multipart/object operations plus PostgreSQL session/offset state. Never use TusDiskStore/local ephemeral disk in a multi-instance or production deployment.
4. Bind each tus file ID to its upload-session row. Every offset update must be serialized (optimistic version or row lock) and validated against the stored offset. Cross-clinic guessed IDs must return non-disclosing 404/403 behavior without revealing another tenant's session.
5. On completion, stream the object through signature/type validation and ClamAV INSTREAM; fail closed on scanner timeout/outage/invalid response. Validate SHA-256 and final byte length. Do not trust filename extension or Content-Type. DICOM needs a real parser and de-identification review before clinical acceptance; a DICM preamble check alone is not full DICOM validation.
6. Finalize through a durable state machine: `created -> uploading -> scanning -> ready` or `rejected/expired`. Only `ready` files become MedicalFiles rows visible to existing list/download endpoints. Use a transaction/outbox or idempotent finalization plus compensating object deletion and a reconciliation worker so a process crash cannot expose a partial file or leak orphan objects.
7. Enforce maximum file size, per-clinic quotas, upload concurrency, request timeouts, rate limits, expiration and termination. Avoid buffering whole files in ASP.NET memory. Apply TLS outside Development and keep S3 credentials backend-only.
8. Audit creation, completion, rejection, expiry and termination with actor/clinic/session IDs only; never log bearer tokens, file bytes, sensitive filenames or patient details.
9. Back up and restore both upload-session/medical-file metadata and object bytes. Define orphan detection, retention, legal hold and deletion behavior.

## Required tests

- Two clinics: each can create/resume/finalize/read its own synthetic upload; cross-clinic HEAD/PATCH/DELETE and guessed IDs reveal no existence or metadata.
- Interrupt a large synthetic upload at multiple offsets, restart API/container, resume at the exact durable offset and verify final SHA-256.
- Concurrent PATCH requests cannot corrupt offsets or append duplicate bytes.
- Expired, terminated, checksum-invalid, over-quota and over-limit uploads are rejected and cleaned.
- EICAR test signature is rejected by ClamAV; scanner unavailable/timeout/malformed verdict returns fail-closed and no object becomes ready.
- S3 outage during chunk upload/finalize, PostgreSQL failure after object completion, and process crash between object and metadata commits are reconciled without orphan exposure.
- Restore a backup to an isolated target and verify both file bytes and metadata.
- Verify no partial uploads appear in the existing medical-file list/download API.

## Release gates

- [ ] Confirm maintained tusdotnet NuGet version and .NET 10 compatibility; pin package version and lockfile.
- [ ] Review the community S3 adapter or complete an independently reviewed SeaweedFS adapter.
- [ ] Implement session schema, migration, FORCE RLS and startup-guard checks.
- [ ] Implement endpoint authentication and per-request tenant/patient authorization.
- [ ] Implement durable offset/locking and multipart lifecycle.
- [ ] Implement scanning, finalization state machine and reconciliation worker.
- [ ] Pass all tests above on disposable PostgreSQL 17 + SeaweedFS + ClamAV.
- [ ] Verify backup/restore of metadata and objects.
- [ ] Obtain independent security/privacy review and explicit owner approval.

No production patient data, public endpoint, production credential or main-branch change is permitted during this work.
