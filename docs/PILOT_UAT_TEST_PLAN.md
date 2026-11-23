# Dental Clinics MR — one-clinic pilot UAT plan

**Release state: NO-GO until every mandatory gate is evidenced and signed.** This plan is for an isolated staging environment using synthetic patients, synthetic staff and generated files only. Never copy production patient records into UAT.

## 1. Purpose and entry criteria

UAT proves that a named clinic can complete its agreed workflows safely; it does not replace security testing, clinical validation, legal review or disaster-recovery testing.

Entry criteria:

- The exact release commit and container image digests are recorded.
- Required CI suites execute on a real runner and pass; job logs and artifacts are retained.
- PostgreSQL migration baseline and least-privilege runtime/migrator roles are approved and rehearsed on clean and upgrade databases.
- Clinic-level RLS and application authorization pass independent negative tests.
- Trusted proxy, HTTPS, secrets, encrypted volumes, KMS, malware scanning and upload staging are configured and verified on the target environment.
- Backup/restore, monitoring, alert delivery, incident contacts and rollback have been exercised.
- Clinic owner, clinical lead, privacy/legal reviewer and technical release owner are named.

If any entry criterion is missing, UAT may continue only as a synthetic engineering test; it cannot authorize clinical use.

## 2. Test identities and fixtures

Create two synthetic tenants: Clinic A and Clinic B. Create separate synthetic users for platform operator, clinic owner, dentist, dental assistant, receptionist and accountant. Use generated names such as UAT Patient A-001, fake phone numbers in reserved/test ranges, synthetic medical history, synthetic radiographs and clearly watermarked documents.

No user may share credentials. Record the role, tenant, device ID and test fixture ID for every test. Do not use real phone numbers, personal identifiers, radiographs or copied clinical narratives.

## 3. Mandatory acceptance matrix

| ID | Scenario | Steps | Expected result / evidence |
|---|---|---|---|
| UAT-SEC-01 | Cross-clinic patient isolation | Sign in as Clinic A staff; attempt to list, search, read, update and delete Clinic B patient IDs through UI and direct API calls. | Every unauthorized request is denied without leaking patient fields; PostgreSQL RLS independently blocks access. Preserve redacted response and database proof. |
| UAT-SEC-02 | Cross-clinic file isolation | Attempt to download a Clinic B attachment using Clinic A credentials, guessed object IDs and stale upload IDs. | Denied at API and storage authorization layers; no object metadata or bytes are returned. |
| UAT-SEC-03 | Role boundaries | Test every screen and API as receptionist, assistant, dentist, accountant, owner and platform operator. | Only explicitly granted actions succeed; platform operator sees approved clinic metadata, not clinical records. |
| UAT-SEC-04 | Device revocation | Revoke a test device while it is offline, reconnect it, and replay queued requests. | Revoked device cannot refresh, download or upload; rejected operations are auditable and do not silently reappear. |
| UAT-CLN-01 | Patient registration and consent | Register a synthetic patient, record the approved notice/consent version and verify correction/access workflow. | Required fields are validated; consent evidence is attributable, timestamped and revocable where applicable. |
| UAT-CLN-02 | Appointment lifecycle | Create, reschedule, cancel and complete appointments; test concurrent booking of the same slot. | Time zone, clinic calendar, conflict handling and audit trail are correct; no silent double booking. |
| UAT-CLN-03 | Dental chart and treatment | Record tooth/surface findings, diagnosis, treatment plan and completed procedure. | Correct tooth notation and history are preserved; edits are attributable and prior clinical versions remain traceable. |
| UAT-CLN-04 | Prescription and clinical record | Create, review, amend and print a synthetic prescription and clinical note. | Only authorized clinicians can sign; amendments preserve history; print/PDF output matches approved clinic format. |
| UAT-FILE-01 | Interrupted resumable upload | Upload a synthetic image/PDF, interrupt network mid-stream, reconnect and resume using the same upload identity. | Upload resumes without duplicate object or metadata; final SHA-256 matches source. |
| UAT-FILE-02 | Malware fail-closed | Submit a harmless antivirus test fixture and simulate ClamAV unavailable/timeout. | Infected or unscannable content is quarantined/rejected; it is never served to users. |
| UAT-FILE-03 | KMS rotation and restore | Store objects before and after a test-key rotation; restore OpenBao and object data in an isolated environment. | Both generations decrypt; hashes match; old key versions remain until retention/restore evidence permits retirement. |
| UAT-FIN-01 | Invoice and payments | Generate an invoice, record cash/bank/mobile-money payment, partial payment, refund and debt settlement. | Amounts, currency, clinic and patient links are correct; each posted journal balances and retries are idempotent. |
| UAT-FIN-02 | Accounting segregation | Attempt to post, reverse and export accounting entries using non-accounting roles. | Unauthorized actions are denied; adjustments are attributable and append-only audit evidence is present. |
| UAT-SYNC-01 | Offline clinical write | Disconnect the device, create a synthetic clinical operation, reconnect and sync twice. | Operation is eventually synchronized once; operation ID/idempotency prevents duplicate clinical records. |
| UAT-SYNC-02 | Concurrent conflict | Edit the same synthetic record on two devices while offline, then reconnect in both orders. | Documented conflict policy is applied; no silent overwrite or lost clinical update; user sees actionable conflict state. |
| UAT-OPS-01 | Backup freshness and PITR | Create marker transactions, take a backup, restore to a chosen timestamp on an isolated host. | Target transactions before/after the recovery point are correct; measured RPO/RTO and row counts are recorded. |
| UAT-OPS-02 | Full service recovery | Restore database, object store, OpenBao key material and required configuration to a clean host. | Referenced files decrypt and hash-match; RLS remains enabled/forced; API becomes ready; no cross-clinic access occurs. |
| UAT-OPS-03 | Single-clinic recovery | Export/restore Clinic A using the approved tenant-aware process while Clinic B remains isolated. | Clinic A records and linked objects reconcile; Clinic B data is not exposed or modified. |
| UAT-OBS-01 | PHI-safe telemetry | Exercise patient search, chart, upload, login failure and sync; inspect API, Caddy, host, traces and alerts. | No names, phone numbers, diagnoses, notes, tokens, cookies, request bodies or unredacted query strings appear. |
| UAT-OPS-04 | Failure and update | Stop API, stop PostgreSQL in staging, fill a test volume, rotate a secret, deploy a new image and execute rollback. | Alerts fire, readiness fails safely, writes are not acknowledged falsely, restart/recovery follows runbook and rollback does not corrupt schema. |

## 4. Performance and capacity acceptance

Before the run, the product owner and clinic lead must approve a workload profile based on expected concurrent users, appointment peaks, patient search, chart reads/writes, file sizes, sync queue depth and report generation.

Record hardware, image digests, dataset size, concurrency, warm-up, duration and network conditions. Measure API p50/p95/p99 latency, error rate, throughput, database connections/locks/slow queries, CPU, memory, disk IOPS, object-store throughput and sync backlog.

Do not invent a universal latency target. Set numeric SLOs before testing, then test at the expected pilot peak plus an agreed safety margin. A successful average response time is not sufficient if p95/p99, error rate, sync backlog or database saturation violate the approved SLO.

## 5. Pass/fail and stop rules

Mandatory pass conditions:

- 100% of critical safety/security cases pass.
- Zero cross-clinic disclosure or write succeeds.
- Zero duplicate clinical operation after retry/reconnect.
- All restored object hashes match and all required keys are recoverable.
- No unresolved Critical or High security finding unless formally accepted by the accountable risk owner with compensating controls.
- All backup, restore, alert, update and rollback evidence is attached.
- Clinical lead, clinic owner, privacy/legal reviewer and technical owner sign the final report.

Stop immediately for any cross-clinic access, wrong-patient display, lost/duplicated clinical operation, corrupted attachment, unbalanced posted ledger, PHI leakage to logs, missing backup, failed key recovery or unapproved external data transfer. Preserve evidence without copying unnecessary patient data.

## 6. UAT evidence record

For every test, record: test ID, release commit, image digest, tester, role, clinic, device, UTC start/end, fixture IDs, expected result, actual result, pass/fail, redacted evidence link, defect ID and retest result.

Final decision:

- [ ] Engineering entry criteria passed.
- [ ] Clinical workflows accepted by the clinic lead.
- [ ] Security and tenant-isolation accepted independently.
- [ ] Recovery and rollback accepted by operations.
- [ ] Privacy/legal/APD requirements completed.
- [ ] Clinic owner authorizes the controlled pilot.
- [ ] Product owner authorizes the exact release commit.

**A UAT pass is not an APD authorization, legal opinion, penetration-test certificate or permission to use real patient data by itself.**
