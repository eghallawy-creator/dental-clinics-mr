# Pilot UAT and release acceptance plan

**Status: NOT AUTHORIZED for real patient data.** This plan is for a synthetic-only staging environment until every legal, security, migration, backup and operational gate in [PRODUCTION_LAUNCH_GATES.md](PRODUCTION_LAUNCH_GATES.md) is signed.

## 1. Purpose and roles

Validate one-clinic workflows before any controlled pilot. Use synthetic identities, synthetic clinical notes and generated test images only.

Required signatories:
- Product owner: scope, release decision and rollback authority.
- Clinic lead: workflow accuracy and staff acceptance.
- Clinical safety reviewer: clinical terminology, record integrity and correction workflow.
- Security/privacy reviewer: tenant boundaries, access controls, audit and privacy controls.
- Operations lead: deployment, backup, monitoring, incident response and restore evidence.

A tester must not approve their own security or recovery evidence.

## 2. Entry criteria — all mandatory

- Exact release commit identified; dependency PRs merged in dependency order; all required CI jobs have allocated runners and green results.
- Production migration baseline exists and has been rehearsed against empty and previous-version PostgreSQL databases. No production use of EnsureCreated.
- Runtime DB identity is non-owner, non-superuser, has no BYPASSRLS and cannot assume migration/admin roles.
- RLS is enabled and forced on every tenant-owned table; negative tests cover API, raw SQL, background jobs and storage authorization.
- Trusted Caddy proxy IP is fixed and configured; direct API ingress is blocked; TLS issuance and renewal are tested.
- Secret manager, key rotation, encrypted staging volume and object encryption are operational.
- SeaweedFS, Tus, ClamAV, OpenBao Transit and PostgreSQL coordinated restore is proven with synthetic objects.
- pgBackRest PITR and Restic clean-host restores are measured; off-host copy is available.
- Alert routing, log redaction, incident runbooks and rollback image/database recovery point are tested.
- Privacy/legal/APD review and hosting contracts are complete before any real record is considered.

If any item is missing, record UAT as BLOCKED rather than waiving the criterion.

## 3. Test environment and data

- Isolated staging account, network and DNS; no production credentials or production data.
- Two synthetic clinics (Clinic A and Clinic B), at least five synthetic roles, and multiple enrolled test devices.
- Synthetic patients, appointments, odontograms, treatment plans, prescriptions, invoices, payments and generated radiographs.
- Unique test run ID; capture commit SHA, container digests, migration version, configuration revision and test timestamps.
- Logs and screenshots must not contain real patient information, tokens, cookies or secret values.

## 4. Functional acceptance scenarios

| ID | Scenario | Expected result / evidence |
|---|---|---|
| UAT-001 | Create a synthetic patient in Clinic A | Record persists; clinic_id is assigned server-side; authorized staff can retrieve it |
| UAT-002 | Attempt to read or modify Clinic A patient from Clinic B | Denied at API and database layers; no metadata leakage |
| UAT-003 | Appointment create, reschedule and concurrent booking | One valid booking; conflicting write receives deterministic conflict response |
| UAT-004 | Record dental visit and FDI odontogram findings | Correct patient, clinic, author and timestamps; amendment is auditable |
| UAT-005 | Complete treatment and issue invoice | Invoice lines, totals, taxes and currency reconcile to approved rules |
| UAT-006 | Retry invoice/payment with same idempotency key | Exactly one financial operation; same payload returns stable result |
| UAT-007 | Retry same idempotency key with altered payload | Rejected; original financial record remains unchanged |
| UAT-008 | Partial payment, refund and outstanding balance | Ledger and patient balance reconcile; no duplicate posting |
| UAT-009 | Upload synthetic image/PDF through Tus | Upload resumes after interruption; size/type limits enforced; SHA-256 matches |
| UAT-010 | Upload malware test fixture | ClamAV blocks finalization; no object is exposed to users |
| UAT-011 | Revoke test device | Subsequent sync/auth requests fail; revocation is audited |
| UAT-012 | Arabic RTL and French LTR workflows | Layout, labels, date/number formatting and print output remain usable |
| UAT-013 | Print synthetic invoice/receipt | Correct clinic identity, currency, totals and page layout |
| UAT-014 | Staff deactivation and role downgrade | Next authorized request is denied; existing sessions are invalidated according to policy |
| UAT-015 | Export synthetic clinic data | Export is complete, access-controlled, auditable and excludes other clinics |

Clinical sign-off must verify that the software does not silently overwrite a signed clinical entry. Corrections must preserve authorship, timestamps and the prior value according to the approved clinical record policy.

## 5. Resilience and security acceptance

| ID | Fault injection | Pass condition |
|---|---|---|
| RES-001 | Stop API during a write | Client sees a retryable/failed result; retry does not duplicate the operation |
| RES-002 | Drop network during Tus PATCH | Upload resumes from server-confirmed offset; final SHA-256 matches |
| RES-003 | Restart PostgreSQL | API readiness fails while DB is unavailable and recovers after DB returns |
| RES-004 | Expire OpenBao KMS token | Alert fires before expiry; controlled rolling restart restores KMS without data loss |
| RES-005 | Rotate Transit key | Pre-rotation and post-rotation objects remain readable |
| RES-006 | Fill staging disk / object-store quota | Upload fails closed; no partial object becomes clinically visible |
| RES-007 | Stop ClamAV | File finalization fails closed; health alert is raised |
| RES-008 | Restore PostgreSQL to PITR target | Expected synthetic rows and referential integrity restored |
| RES-009 | Restore object store and OpenBao keys | Every referenced test object decrypts and matches SHA-256 |
| RES-010 | Restore one clinic export | Clinic A restored; Clinic B records are absent and inaccessible |
| SEC-001 | Spoof X-Forwarded-For from an untrusted client | Header is ignored; rate limiting uses actual peer address |
| SEC-002 | Directly access API/DB/object-store ports from public network | Connection is blocked |
| SEC-003 | Use wrong clinic, role or revoked device | Denied and metadata-only audit event emitted |
| SEC-004 | Search logs/traces for synthetic canary secrets and identifiers | No credentials, tokens, clinical text or patient identifiers appear |
| SEC-005 | Run secret, dependency, SBOM, image and DAST scans | No unresolved Critical/High finding unless formally risk-accepted with compensating controls |

## 6. Performance and capacity

Before pilot approval, agree a representative workload model with the clinic. Test at 1x expected peak and at least 2x peak headroom. Record hardware, dataset size, concurrency, test duration and p50/p95/p99 latency.

Minimum evidence:
- API throughput and latency for patient search, appointment writes, clinical note writes, invoice/payment writes and file upload.
- PostgreSQL connection saturation, slow queries, locks, CPU, memory, IOPS and storage growth.
- Upload throughput, resume behavior and antivirus queue latency.
- Flutter cold start, screen transitions and low-bandwidth behavior on supported physical devices.
- No cross-tenant leakage, lost writes, duplicate financial operations or unbounded queue growth under load.

Do not invent a pass threshold after seeing results. The clinic/product owner must approve numeric SLOs before the test run.

## 7. Defect severity and decision

- **Critical:** cross-clinic disclosure, unauthorized clinical/financial mutation, data loss, unencrypted sensitive data, unrecoverable backup/key loss. Immediate NO-GO.
- **High:** broken authentication/authorization, failed restore, duplicate financial posting, unsafe clinical record overwrite, unavailable core workflow. NO-GO.
- **Medium/Low:** usability or non-critical defects with documented workaround and owner; acceptance requires explicit clinic approval.

UAT result: PASS only when every mandatory scenario passes, evidence is attached, and all signatories approve. Otherwise BLOCKED or FAIL.

## 8. Evidence record template

For each scenario record:
- Test ID and outcome (PASS/FAIL/BLOCKED).
- Test run ID, timestamp and tester.
- Commit SHA, image digest and migration version.
- Synthetic fixture IDs only.
- Steps, expected result and observed result.
- Redacted logs, screenshots and metrics.
- Defect link, severity, owner and retest result.

## 9. Pilot progression and rollback

1. Internal staging with synthetic data only.
2. Clinic staff training using synthetic accounts and data.
3. Formal UAT and signed release decision.
4. If and only if all legal/privacy and security approvals are complete, a limited one-clinic pilot may be authorized with named users, capped scope, daily audit review and an on-call owner.
5. Stop onboarding immediately on suspected cross-tenant access, unexplained data mutation, stale/failed backups, KMS/key loss, repeated service outage or a Critical/High security finding.
6. Roll back to the last approved application image and recover database/object/key state using the rehearsed procedure. Never improvise a production restore.

**No patient data may be used in UAT.** Real-data activation requires a separate written go/no-go approval after the full release gate.
