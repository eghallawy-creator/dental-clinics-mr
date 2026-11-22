# Stage 5 recovery evidence and release gates — issue/PR #37

**Scope:** disposable development fixtures only. This file is **not** a production
restore authorization, an RPO/RTO service-level agreement or proof of physical
server recovery. Do not load real patients, production credentials, or mounted
production volumes into the synthetic drills.

## What is actually runnable in this change

```bash
python3 scripts/test_clinic_recovery_synthetic.py
DENTAL_CLINIC_RECOVERY_DRILL_CONFIRM=SYNTHETIC_ONLY \
  python3 scripts/drill_clinic_recovery_synthetic.py \
  --report /tmp/dental-clinic-recovery-evidence.json
```

The drill creates **two fake clinics** in two temporary SQLite databases, a
synthetic backup medical-file set, and a distinct empty recovery output folder.
It restores only clinic A's patient/medical-file rows, verifies composite
patient/clinic references and every recovered file's SHA-256, and asserts that
clinic B's rows and file outputs do not change. It also injects a failure after
rows have been deleted and verifies the database transaction rolls back.
Negative tests cover missing/tampered/symlinked objects, an invalid tenant, and
cross-clinic patient references. The report distinguishes this contract fixture
from a PostgreSQL **RLS** security test. No real S3, PostgreSQL server, KMS or
clinical application is contacted.

## Critical distinction: synthetic contract vs real tenancy

Tenant-scoped SQL with `WHERE clinic_id = ...` does **not** by itself prove
PostgreSQL row-level security. PostgreSQL superusers and roles with `BYPASSRLS`
can bypass policies, and table owners normally bypass RLS unless forced. A
production-bound test must use the real migrations, non-bypass runtime roles,
`FORCE ROW LEVEL SECURITY`, and positive/negative two-clinic read/write checks.
See the PostgreSQL 17 RLS documentation:
https://www.postgresql.org/docs/17/ddl-rowsecurity.html.

A safe clinic-level restore implementation must follow this sequence:

1. Recover full PostgreSQL and matching object snapshot to **independent, isolated**
   staging infrastructure, at a verified common recovery point. Never write a
   physical cluster backup or tenant dump over the production database.
2. Enumerate selected clinic's records under the deployed and verified tenant
   security model, then validate patient references, FK graph, operation IDs,
   user/device ownership, audit invariants, and a **table allow-list** derived
   from the actual migrated schema. Do **not** use a generic shared-DB `pg_dump`
   as a one-clinic recovery plan.
3. Select medical object keys from the restored database's `MedicalFiles` metadata
   and verify all keys, byte lengths and SHA-256 against the *completed* Restic
   export. No key is inferred from a filename, clinic ID or path; opaque object
   keys are not tenant-scoped by themselves.
4. Produce an operator-reviewed, redacted diff with counts and changes. Execute
   the approved import inside a controlled transaction under maintenance/clinic
   write-fencing, with durable audit evidence, compensating actions and a tested
   rollback plan. Reconcile object state before enabling reads. Do not expose
   the restore through the public clinic API.
5. After the import, prove clinic B and all other clinics unchanged, execute
   cross-tenant authorization/RLS tests, verify the application's API and hashes,
   and have a second authorized reviewer approve the result.

The SQLite demonstration implements **only** the synthetic row/file and rollback
contract. Steps 1–5 require real PostgreSQL, the integrated security migrations,
attached SeaweedFS objects, independent infrastructure and operator authority.

## Full-server and PITR acceptance tests (still required)

- **Local:** run the existing pgBackRest synthetic Docker drill, requiring
  full/differential/incremental metadata, WAL coverage, pre/post marker checks,
  and separate-volume restoration. Capture JSON evidence. No production DB.
- **Remote:** run the existing pgBackRest S3 synthetic drill, requiring a
  repository-2-only PITR restore after source-host access is removed. The
  existing single-node SeaweedFS fixture is **not** independent recovery.
- **Files:** run the existing Restic local and S3 drills with
  `restic check --read-data`, actual restore and SHA-256 equality. Clinical
  export sources must pass `scripts/validate_restic_source.py` before backup.
- **Replacement host:** provision an empty host with no primary DB/object-store
  disks, install compatible binaries and validated TLS/secret configuration,
  restore PostgreSQL + WAL, matching medical objects, filer metadata/volume
  bytes when applicable, and OpenBao Raft with its separately escrowed seal
  material; then decrypt pre-/post-rotation synthetic objects and start the API
  behind a private network. Record boot to API-ready duration. The current
  GitHub Actions fixtures do **not** perform this end-to-end test.
- **Failure exercises:** independent recovery after original host loss,
  simulated PostgreSQL corruption, missing/corrupt WAL, removed object,
  incorrect decryption keys, S3 access denied, interrupted restore, and
  concurrent writes while a clinic is fenced. Test that every unsafe state
  fails closed, with no cross-clinic data disclosure.

Official references:
- pgBackRest PITR + repository selection: https://pgbackrest.org/user-guide.html
- PostgreSQL 17 archive/PITR requirements: https://www.postgresql.org/docs/17/continuous-archiving.html
- Restic verification/restore: https://restic.readthedocs.io/en/stable/
- OpenBao Raft snapshot restore: https://openbao.org/docs/commands/operator/raft/

## RPO / RTO worksheet — do not substitute timer intervals for evidence

For each executed drill, save:

| Field | Required evidence |
| --- | --- |
| `backup_set_id` | Verified pgBackRest repository + set label |
| `remote_wal_contiguous_through_utc` | Last confirmed remote WAL coverage, not last archive attempt |
| `medical_export_started_at_utc` | Timestamp from completed, verified medical object manifest |
| `restic_snapshot_id` | Restored snapshot ID and full data check result |
| `openbao_snapshot_id` | Restored key-state snapshot; recovery material custody proof |
| `failure_simulated_at_utc` | Timestamp at which clean-host recovery starts |
| `pitr_target_utc` | Actual achieved PostgreSQL restore target |
| `files_verified_at_utc` | Restored object SHA-256 and DB metadata check |
| `api_ready_at_utc` | First private API health success after isolation checks |
| `clinic_a_restored/clinic_b_unchanged` | RLS-backed read/write evidence, not a SQLite query |

**Common recovery-point ceiling:** no newer than the earlier of (a) confirmed
contiguous remote WAL coverage and (b) the beginning of the matching completed
medical-object export. This bound is a *ceiling* only; the actual common point
also depends on the consistency/write fence and the full backup+WAL chain.

**Observed RPO** = failure timestamp − latest **verified usable common recovery
point**, measured for the failure and validated against a restored database/file
pair. **Observed RTO** = actual API-ready timestamp − failure timestamp, including
host provisioning, key restoration, DB and object restore, integrity verification,
RLS checks and application startup. The SQLite fixture's
`isolated_restore_seconds` is **not** a production RTO measurement.

Schedule examples (WAL continuously, files daily) do not establish an RPO/SLA;
attachments may be almost a day old. Set and approve clinic-specific RPO/RTO,
retention, immutable-copy compatibility, capacity alerts and on-call rotation
after measured restores and legal/privacy review.

## Unmet external prerequisites

- An independent S3 account/bucket/endpoint, TLS, versioning/immutability and
  restricted IAM credentials supplied by the deployment operator.
- Actual DB-aware S3 medical-object exporter, consistent completed manifests,
  file-store restore integration, deployed PostgreSQL 17 migrations and two-clinic
  RLS test roles (PR #72 and relevant storage branch must be integrated).
- OpenBao clean-cluster restore with correct unseal material and successful
  decryption of test objects; offsite recovery-secret escrow.
- Hosted GitHub Actions runner allocation/billing access, or an owner-approved
  Docker-capable alternate CI executor. Never call a job "passed" when it had
  zero steps/runner ID 0.
- Production restoration approval and a nonproduction clean-host rehearsal.

No destructive pruning, remote backup deletion, production migration, key
rotation or automatic cutover is authorized by this document.
