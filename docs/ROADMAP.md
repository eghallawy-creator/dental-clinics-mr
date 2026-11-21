# Roadmap — checkpoints

- [x] Private repo, isolated feature branch, API core and PostgreSQL model.
- [x] Flutter Arabic responsive prototype (requires server connection).
- [x] Patient creation, visits, appointment/invoice read models and payment API.
- [ ] Verify CI build and widget/API tests.
- [x] Prototype UI for creating appointments, invoices and payments, plus FDI chart (synthetic/online only).
- [x] Five active account limit and owner-only deactivation with online token recheck.
- [ ] MFA, secure onboarding, full device/session revocation and audit coverage.
- [x] Executable Drift and PowerSync local-only synthetic SQLite labs (UNENCRYPTED).
- [x] Experimental OS-backed device key store for a non-clinical test key only (flutter_secure_storage).
- [x] Local-only restic backup/check/restore drill using an auto-generated fake fixture.
- [ ] Encrypted offline-first clinical store and durable outbox.
- [x] Prototype UUID retry guards for patients, appointments, invoices, payments, tooth findings.
- [ ] Real remote sync service, strict clinic scopes, conflicts, consent and LAN bridge.
- [x] Basic tenant-scoped FDI odontogram and treatment plans.
- [x] Development-only synthetic PNG gallery with clinic-scoped reads, hash guard and audit (FAKE pattern only).
- [ ] Real clinical images, DICOM attachments, secure object storage and stock management.
- [ ] Robust accounting ledger with payments, refunds and reconciliation.
- [ ] Explicit consent and audited cross-clinic sharing after legal clearance.
- [ ] Production migrations, security audit, backup/restore, monitoring.
- [ ] Pilot with a few clinics, then gradual onboarding toward 200 clinics.

No public launch or real patient data until all clinical, security and legal requirements are met. No merge to main without explicit approval.
