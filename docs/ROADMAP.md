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
- [x] Separate five-minute, clinic/role-scoped PowerSync JWT issuer and audit trail (review branch; Service is not deployed).
- [x] Opt-in PowerSync 1.29.1 PostgreSQL storage and role-filtered Sync Streams configuration examples.
- [x] Encrypted clinical PowerSync schema foundation (12 synced read-model tables + local-only conflict table; synthetic tests only).
- [x] OS secure-storage clinical DB key vault and AES-256-GCM recovery bundle; encrypted database-file restore test (synthetic data only).
- [x] Patient-only API-backed PowerSync upload lane with tenant-scoped replay receipts, optimistic version checks and durable local conflict preservation.
- [x] Added real PostgreSQL CI stream-query test for two clinics/five roles (awaiting successful GitHub Actions execution).
- [x] Trusted-device registry with encrypted per-device HMAC proof keys, owner listing/revocation and replay-resistant offline lease issuance (12-hour maximum).
- [x] Flutter offline lease signature/identity/role/expiry verifier and mandatory database-open authorization callback.
- [ ] Connect encrypted clinical DB and PowerSync connector to Flutter login/session lifecycle.
- [ ] Validate PowerSync Service YAML and streams using the pinned Service runtime.
- [ ] Extend transactional uploads to appointments, visits, billing, alerts, odontogram, treatment plans and lab cases.
- [ ] Connect trusted-device registration, offline lease renewal, logout clearing and revocation disconnect to the Flutter app lifecycle.
- [ ] Production key rotation/migration, encrypted backup/restore orchestration and recovery-code UX.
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

No public launch or real patient data until all clinical, security and legal requirements are met. No merge to main without explicit approval.
