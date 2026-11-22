# Architecture — Dental Clinics MR

## Scope
Mauritanian dental-clinic management platform planned for approximately 200 independent clinics, five staff accounts per clinic, Arabic and French interfaces, clinical visits, appointments, accounting, and eventually secure consent-based exchange.

## Implemented engineering prototype
- ASP.NET Core 10 API using PostgreSQL and Entity Framework Core.
- JWT sign-in and role-restricted, clinic-scoped patient and financial APIs.
- Idempotency keys on patient creation/payment, patient version checks, FDI tooth validation.
- Flutter Arabic interface for Windows/Android/iOS from the same Dart codebase.
- Current Flutter client is **online only**, requires a reachable API server.
- Development-only medical-file API backed by SeaweedFS S3; clinic-scoped PostgreSQL `MedicalFiles` metadata with FORCE RLS, backend-only credentials, opaque object keys, SHA-256 verification and SSE-S3 AES256 confirmation on writes and reads.
- Uploads require a fail-closed ClamAV INSTREAM verdict before persistence; a harmless EICAR integration fixture verifies rejection. GitHub Actions runners are currently not allocated, so runtime tests remain unverified.
- PostgreSQL also has additive tenant-scoped `TrustedDevices` and append-only `SyncOperationReceipts` tables with RLS from `20261122_powersync_device_security.sql`; the prototype `DeviceEndpoints.cs` remains excluded from compilation until secret protection and route integration are reviewed.
- The local lab injects KEK and wrapping passphrase outside the SeaweedFS data volume; production KMS/key rotation, managed S3 credentials, TLS termination, deep file validation/de-identification, retention, orphan reconciliation, encrypted offline cache and verified object+database backups remain incomplete.
- No actual production EHR and no authorization for sharing records between clinics.

## Later architecture
- Device-enrolled secure session, MFA and server-side revocation checks.
- Encrypted per-device SQLite/SQLCipher, durable outbox, conflict review and acknowledgements.
- Optional small LAN gateway for in-clinic operations during internet outage.
- Patient consent and identity verification before inter-clinic transfer.
- Audited authorization on every medical record access.
- Verified backups, restore rehearsals, migration scripts, monitoring and legal clearance.

Never use the engineering prototype with real patient identities or images.
