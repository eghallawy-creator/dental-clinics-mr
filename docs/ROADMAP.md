# Roadmap — checkpoints

- [x] Private repo, isolated feature branch, API core and PostgreSQL model.
- [x] Flutter Arabic responsive prototype (requires server connection).
- [x] Patient creation, visits, appointment/invoice read models and payment API.
- [ ] Verify CI build and widget/API tests.
- [x] Prototype UI for creating appointments, invoices and payments, plus FDI chart (synthetic/online only).
- [x] Five active account limit and owner-only deactivation with online token recheck.
- [x] Store the short-lived (30-minute) access token in OS-backed secure storage; revalidate it against /api/v1/me on app startup and clear it on logout/401.
- [x] Platform-admin control-plane prototype: separate platform login, metadata-only clinic directory, clinic suspension/reactivation and platform audit.
- [x] Platform plan catalogue in MRU, clinic + initial-owner provisioning, manual subscription assignment/cancellation, historical price/seat snapshots and Flutter admin controls (no payment gateway).
- [ ] Production platform-admin provisioning, MFA, recovery, key rotation and independent audit archive.
- [ ] Separate least-privilege PostgreSQL role/connection for the platform control plane; prove it cannot SELECT clinical tables and can access only approved metadata/aggregate views.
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

No public launch or real patient data until all clinical, security and legal requirements are met. No merge to main without explicit approval.
