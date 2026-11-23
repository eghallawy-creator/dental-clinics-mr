# Pilot clinic UAT — FAKE records only

**Entry gate:** staging server and test devices isolated from production; no patient names, photos, medical files, or credentials from real clinics. Every test record is visibly marked `SYNTHETIC`. Do not open to real data before security, clinical and legal approval.

**Proposed reviewers:** clinic director, dentist, receptionist, cashier/accountant, privacy/security reviewer, release manager. Record test date, application commit SHA, environment, device/OS, tester role, expected result, observed result, evidence location, defect ID and retest status in an approved restricted tracker.

| ID | Test with imaginary data | Required outcome |
|---|---|---|
| U01 | Register Clinic A and Clinic B | Independent tenant IDs and directory boundaries |
| U02 | Reception in A registers patient and books chair | Patient + slot persist only for A; repeat submission idempotent |
| U03 | Reception in B guesses A patient ID | 403/404 with no patient metadata leaked |
| U04 | Dentist in A records allergy/medical alert | Visible to authorized clinicians, audited without notes in logs |
| U05 | Record FDI tooth, treatment, consent and prescription | Correct patient/teeth, role checks and consent version |
| U06 | Book two appointments for same chair/time | Concurrency protection or explicit conflict handling |
| U07 | Complete treatment and create invoice in MRU | Correct line totals, no duplicate charge on retry |
| U08 | Partial payment/debt, credit or reversal | Balanced double-entry accounting, receipt and audit |
| U09 | Purchase consumable and update inventory | Nonnegative policy / expiry and traceability as configured |
| U10 | Search, print and export PDF/Excel | Correct tenant scope, patient privacy and printable Arabic/French |
| U11 | Switch French LTR ↔ Arabic RTL | Navigation, forms, dates, MRU and FDI labels remain usable |
| U12 | Disable staff user or revoke device | Immediate access denial, no reuse of cached credentials |
| U13 | Upload interrupted FAKE X-ray/PDF; resume | Hash match, tenant ownership, private encrypted object and AV pass |
| U14 | Wrong-tenant download or signed URL replay | No unauthorized read or cross-clinic metadata leak |
| U15 | Disconnect app; reconnect; concurrent edits | Approved data subset only; deterministic conflict treatment, no data loss |
| U16 | Force token expiration and long offline interval | No unapproved access or clinical writes |
| U17 | Simulate API restart and PostgreSQL outage | Graceful errors, readiness 503, recovery without duplicates |
| U18 | Restore DB, WAL, files and KMS in isolation | Matching object SHA-256 and tenant checks, measured RPO/RTO |
| U19 | Rotate secrets and encryption key in staging | Old authorized objects still readable; revoked key denied as specified |
| U20 | Check dashboard and trigger one alert | Correct severity/on-call delivery; zero sensitive data in alerts |
| U21 | Run agreed p95 load target, then 2× burst | Threshold met and safe overload; no unauthorized record transfer |
| U22 | Upgrade, compatible clients, recover interrupted deploy | Auditable transition, no schema mismatch or duplicate events |
| U23 | Consent/privacy notice and retention/delete request | Legal workflow documented and reviewed, not just a visual button |
| U24 | Test from native iPhone/Android/Windows clients | Actual signed native builds; do not substitute PWA screenshots |

**Exit:** all critical paths U01–U24 supported by real observed results, zero unresolved Critical/High issues (or explicit legally reviewed risk acceptance), cross-clinic isolation/restore signed off, RPO/RTO measured, security review and APD/legal sign-off recorded. If a feature is absent, mark **BLOCKED**, not PASS. This document records planned tests, not executed tests.

**Rollout:** internal FAKE data → closed synthetic pilot → owner + independent security + clinical + APD/legal go/no-go → carefully controlled live pilot (only after written approval) → monitored multi-clinic rollout with rollback/incident contacts.
