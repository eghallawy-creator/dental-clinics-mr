# Production release, update and rollback runbook

**Status: procedure template only. No production host or release has been provisioned.** Execute only after the production launch gates are approved. Never rehearse restore or rollback on the live clinic database.

## 1. Release record

Record before every change:

- Change ID, approver, operator, UTC window and maintenance notice.
- Git commit, PR numbers and dependency/merge order.
- API, web/mobile and infrastructure image digests; SBOM and vulnerability scan.
- Database migration version and expected duration/locks.
- Current backup IDs, latest WAL archive time and last successful restore drill.
- Secret/key versions and rotation impact (never record secret values).
- Expected user impact, smoke tests, rollback trigger and incident contact.

## 2. Hard pre-deployment gates

Stop if any condition is false:

- All required CI workflows ran on an allocated runner and passed for the exact release commit. A zero-step job is missing evidence, not a pass.
- Independent review approved authentication, tenant RLS, runtime/migrator roles, audit immutability, file authorization and sync idempotency.
- Migration baseline and upgrade path were rehearsed on a clean PostgreSQL 17 database and a copy of the prior schema.
- Verified backup exists outside the production failure domain; the restore drill included PostgreSQL, object bytes and OpenBao/KMS recovery.
- DNS, HTTPS, trusted proxy IP, secret injection, encrypted persistent volumes, firewall and private service networks were checked.
- Monitoring, paging/alert delivery, on-call owner and incident runbooks were tested.
- Privacy/legal/APD and clinic pilot approvals are documented.
- The target release has a tested previous image digest and schema-compatible rollback or a reviewed recovery plan.

No real patient data may be loaded while any mandatory gate is incomplete.

## 3. Staging promotion

1. Build the release artifact once from the reviewed commit.
2. Generate an SBOM, scan dependencies and images, and record immutable digests.
3. Deploy those exact digests to isolated staging.
4. Apply migrations with the dedicated migration identity; never run schema creation from the API runtime identity.
5. Run API readiness, authentication, role, RLS, sync, file upload, malware-scan, KMS, invoice/accounting and report smoke tests.
6. Run the mandatory UAT matrix and restore/failure drills with synthetic data.
7. Confirm no PHI appears in application, Caddy, host, CI, trace or alert output.
8. Obtain release-owner approval before production promotion.

## 4. Production change sequence

1. Announce the approved maintenance window and confirm operator access to the host console/VPN.
2. Verify free disk/inodes, PostgreSQL health, object-store health, KMS availability, certificate validity and backup freshness.
3. Take the approved pre-change backup and verify the backup repository/check status. Record the WAL archive position.
4. Put the application into the approved maintenance/read-only mode if the change requires it. Do not invent a maintenance endpoint; use only a tested application capability.
5. Apply the reviewed migration using the migration role. Capture redacted output and migration duration.
6. Deploy the API/web image digests. Keep database, object store, OpenBao and monitoring on private networks.
7. Verify liveness and readiness separately; readiness must include the expected schema version.
8. Run a small synthetic smoke journey: login, create synthetic patient, appointment, clinical entry, invoice, payment and attachment upload/download/hash check.
9. Verify tenant denial with the second synthetic clinic and confirm no sensitive data in logs.
10. Observe the approved stabilization period; inspect error rate, p95/p99 latency, database saturation, sync backlog, storage and alerts.
11. Record outcome, evidence, operator and approval. Resume clinic activity only after the release owner signs.

## 5. Rollback decision tree

- **Application-only defect, schema remains backward-compatible:** stop further rollout, route traffic to the previous verified image digest, run smoke tests, and monitor.
- **Migration is additive and old code compatibility was explicitly tested:** use the approved reverse/forward migration procedure only if the migration owner confirms it is safe. Never assume a down migration is safe for clinical or financial data.
- **Destructive or incompatible schema/data change:** do not point the old application at the changed database. Stop writes, preserve the current state, restore to a separate recovery environment or execute a reviewed forward fix, reconcile transactions and obtain owner approval before switching traffic.
- **Database corruption or suspected ransomware:** isolate the affected host, preserve forensic evidence, revoke compromised credentials/keys as directed, and restore to a clean host using the disaster-recovery plan.
- **KMS/key failure:** do not delete or rotate away old key versions. Recover the key service and validate object decryption before reopening file access.

A rollback is not complete until authentication, tenant isolation, clinical writes, financial ledger balance, file integrity and sync idempotency are rechecked.

## 6. Database and object consistency

PostgreSQL PITR restores a cluster, not one clinic. A per-clinic restore must use the separately approved tenant-aware export/import process and validate foreign keys, ledger references, audit history, RLS and all referenced object hashes.

For full recovery, restore in the documented dependency order: OpenBao/key material and recovery configuration, SeaweedFS data/metadata and encryption settings, PostgreSQL base backup plus WAL to the chosen target, then application configuration and images. Verify every referenced medical object by SHA-256 and test clinic authorization before enabling users.

Never restore directly over the only surviving copy. Preserve the failed system or snapshot where safe and permitted.

## 7. Stop conditions and incident handling

Stop deployment and declare an incident for any cross-clinic access, wrong-patient display, missing/duplicate clinical operation, unbalanced ledger, corrupted or undecryptable file, PHI leakage, unavailable KMS, unexpected external transfer, failed backup or failed readiness check.

Capture UTC timestamps, release commit, image digests, redacted logs, relevant audit IDs and system metrics. Do not copy patient records into GitHub issues or chat. Revoke affected credentials/devices/keys only under the incident plan so evidence and recoverability are preserved.

## 8. Post-release review

Within the agreed review window:

- Confirm backup jobs and WAL archiving resumed successfully.
- Verify alert routing and on-call acknowledgement.
- Recheck certificate renewal, host patch status and container image inventory.
- Review audit/security events and access denials without exporting clinical content.
- Record defects, corrective actions, owners and due dates.
- Update the tested previous release, recovery point and runbook.

## 9. Evidence required for closure

Attach a redacted release record, CI run links, SBOM/scan summary, migration evidence, backup IDs, restore report, UAT result, health/smoke results, monitoring snapshot, approval signatures and rollback drill result.

A successful container start or HTTP 200 health response is not proof of a safe clinical release.
