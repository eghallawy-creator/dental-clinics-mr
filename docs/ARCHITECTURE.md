# Architecture — Dental Clinics MR

## Scope
Mauritanian dental-clinic management platform planned for approximately 200 independent clinics, five staff accounts per clinic, Arabic and French interfaces, clinical visits, appointments, accounting, and eventually secure consent-based exchange.

## Implemented engineering prototype
- ASP.NET Core 10 API using PostgreSQL and Entity Framework Core.
- JWT sign-in and role-restricted, clinic-scoped patient and financial APIs.
- Idempotency keys on patient creation/payment, patient version checks, FDI tooth validation.
- Flutter Arabic interface for Windows/Android/iOS from the same Dart codebase.
- Current Flutter client is **online only**, requires a reachable API server.
- No actual production EHR and no authorization for sharing records between clinics.

## Later architecture
- Device-enrolled secure session, MFA and server-side revocation checks.
- Encrypted per-device SQLite/SQLCipher, durable outbox, conflict review and acknowledgements.
- Optional small LAN gateway for in-clinic operations during internet outage.
- Development prototype: ASP.NET Core medical-file endpoints store opaque S3 objects in SeaweedFS; metadata is clinic-scoped in PostgreSQL `MedicalFiles` with FORCE RLS. Upload/download require a live clinician JWT; clients never receive S3 credentials or object keys.
- S3 uploads request SSE-S3 AES256; local lab persists KEK and wrapping passphrase outside the SeaweedFS data volume. Production key management, TLS, malware scanning, retention, orphan reconciliation, encrypted offline cache and verified object+database backups remain incomplete.
- Patient consent and identity verification before inter-clinic transfer.
- Audited authorization on every medical record access.
- Verified backups, restore rehearsals, migration scripts, monitoring and legal clearance.

Never use the engineering prototype with real patient identities or images.
