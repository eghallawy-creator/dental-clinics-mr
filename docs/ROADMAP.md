# Roadmap — checkpoints

- [x] Private repo, isolated feature branch, API core and PostgreSQL model.
- [x] Flutter Arabic responsive prototype (requires server connection).
- [x] Patient creation, visits, appointment/invoice read models and payment API.
- [ ] Verify CI build and widget/API tests.
- [x] Prototype UI for creating appointments, invoices and payments, plus FDI chart (synthetic/online only).
- [x] Five active account limit and owner-only deactivation with online token recheck.
- [x] Store the short-lived (30-minute) access token in OS-backed secure storage; revalidate it against /api/v1/me on app startup and clear it on logout/401.
- [x] Platform-admin control-plane prototype: separate platform login, metadata-only clinic directory, clinic suspension/reactivation and platform audit.
- [ ] Production platform-admin provisioning, MFA, recovery, key rotation and independent audit archive.
- [ ] MFA, refresh-token rotation, secure onboarding, full device/session revocation and audit coverage.
- [x] Executable Drift and PowerSync local-only synthetic SQLite labs (UNENCRYPTED).
- [x] Experimental OS-backed device key store for a non-clinical test key only.
- [x] Local-only restic backup/check/restore drill using an auto-generated fake fixture.
- [ ] Encrypted offline-first clinical store and durable outbox. Secure token storage does NOT encrypt the SQLite clinical database.
- [x] Prototype UUID retry guards for patients, appointments, invoices, payments, tooth findings.
- [x] Finbuckle signed-claim tenant resolution and EF global filters on clinic-owned entities (draft; CI/security review pending).
- [ ] Audit all filter bypasses, raw SQL and cross-tenant foreign-key paths before production.
- [ ] Real remote sync service, conflict resolution, consent and LAN bridge.
- [x] Basic tenant-scoped FDI odontogram and treatment plans.
- [x] Development-only synthetic PNG gallery with clinic-scoped reads, hash guard and audit (FAKE pattern only).
- [ ] Real clinical images, DICOM attachments, secure object storage and stock management.
- [ ] Robust accounting ledger with payments, refunds and reconciliation.
- [ ] Explicit consent and audited cross-clinic sharing after legal clearance.
- [ ] Production migrations, security audit, backup/restore, monitoring.
- [ ] Pilot with a few clinics, then gradual onboarding toward 200 clinics.

## Distributed object storage — new review work
- [x] Add isolated SeaweedFS lab topology (master, three volume processes, filer, S3 gateway) with persistent volumes and loopback-only host exposure.
- [x] Document byte-preserving object lifecycle, clinic-scoped metadata model, checksum verification and production security gates.
- [ ] Pin and validate a SeaweedFS release; run Compose config and synthetic S3 put/get/checksum integration tests.
- [ ] Obtain a passing Backend CI and API smoke run for the new S3 adapter and its configuration tests. Current jobs across all four workflows fail before runner assignment (runner_id=0; no steps); owner must verify private-repo Actions entitlement/billing budget and runner assignment.
- [x] Add initial .NET S3-compatible object-store adapter with server-generated clinic/file keys, path-style addressing, cancellation support, and strict endpoint/bucket/size configuration validation.
- [x] Add tenant-scoped ClinicalFile metadata and a Development-only synthetic streaming upload route; calculate SHA-256 and store only in quarantine.
- [x] Restrict object reads to the clean prefix and make quarantine promotion retry-safe.
- [ ] Implement production clinic-authorized upload/download API, scan-to-available promotion, streaming SHA-256 verification, and download audit.
- [x] Add idempotent PostgreSQL ClinicalFiles schema script with clinic-aware patient/clinic foreign keys and tenant-filter isolation unit test.
- [ ] Apply and validate the schema against PostgreSQL; add RLS/database-role enforcement and integration tests.
- [ ] Add TUS resumable upload, quarantine, ClamAV scanning and KMS envelope encryption.
- [ ] Deploy across independent hosts/failure domains; test replication, node loss, backup and full restore.
- [ ] Benchmark real mixed files (JPEG, PNG, DICOM, PDF, video) and prove byte-for-byte recovery at increasing object counts, with a 100-million-object target.

No public launch or real patient data until all clinical, security and legal requirements are met. No merge to main without explicit approval.
