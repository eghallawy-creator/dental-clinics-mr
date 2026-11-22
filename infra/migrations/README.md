# PostgreSQL roles and migrations

The API now requires PostgreSQL row-level security (RLS). Do not start the API
with the root or migration login. Use distinct roles:

- `dental_root`: PostgreSQL provisioning only; never configured in the API.
- `dental_migrator`: NOINHERIT login that owns schema objects and applies reviewed migrations; its only role membership is SET-only access to `dental_auth_definer`.
- `dental_app`: NOINHERIT runtime API login; no SUPERUSER, BYPASSRLS,
  CREATEDB, CREATEROLE, REPLICATION, database/schema CREATE, table ownership,
  or direct/transitive role memberships.
- `dental_auth_definer`: NOLOGIN, NOINHERIT, BYPASSRLS-only role. It owns seven reviewed SECURITY DEFINER functions and has column-level SELECT on
  authentication fields, normalized staff email and the RLS signing secret
  needed by those functions.

## Local synthetic environment

1. Copy `.env.example` to `.env`; replace all passwords and JWT secrets, and
   generate a separate 256-bit hexadecimal RLS key with
   `openssl rand -hex 32` for `DENTAL_RLS_HMAC_KEY`.
2. Start PostgreSQL: `docker compose --env-file .env -f infra/compose.yaml up -d`.
   The init script creates roles and installs pgcrypto on a new data volume. On
   an existing volume, run `sh infra/postgres/init/01-roles.sh` as the PostgreSQL root user.
3. Export the `.env` variables into the shell used for `dotnet` and the
   provisioning script.
4. Create the synthetic demo schema as the migrator:
   `dotnet run --project backend/Dental.Api -- --ensure-demo-schema`.
5. Only after the application tables exist, provision the database-held RLS
   signing secret as the PostgreSQL root user:
   `sh infra/postgres/provision-rls-secret.sh`.
   This ordering is mandatory: the role bootstrap must not create a table before
   EF Core `EnsureCreated`, or EF Core will skip creating the application schema.
6. Apply the additive plan/subscription schema migration as `dental_migrator`:
   `psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_platform_subscription_management.sql`.
7. Apply core tenant RLS as `dental_migrator`:
   `psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261121_postgres_rls_tenant_isolation.sql`.
8. Apply platform subscription RLS and the restricted first-owner provisioning policy:
   `psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_platform_subscription_rls.sql`.
9. Apply tenant-isolated trusted-device and append-only sync-receipt tables:
   `psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_powersync_device_security.sql`.
10. Apply append-only permissions to clinical and platform audit history:
   `psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_audit_append_only.sql`.
11. Bootstrap synthetic clinic owners and the platform operator:
   `dotnet run --project backend/Dental.Api -- --bootstrap-demo`, then
   `dotnet run --project backend/Dental.Api -- --bootstrap-platform-admin`.
12. Start the API using only `ConnectionStrings__Default` (dental_app).

The Development bootstrap command is not a production migration runner. It is
available only with `ASPNETCORE_ENVIRONMENT=Development` and
`DENTAL_DEMO_SCHEMA=true`.

## Controlled deployment

Before applying this migration to any database with data:

1. Take a consistent PostgreSQL backup and verify a restore into an isolated database.
2. Provision the roles as a PostgreSQL bootstrap superuser. The script keeps
   database ownership with that superuser, resets runtime/migrator role
   attributes and memberships, removes excess database/schema CREATE grants,
   and transfers public-schema tables and sequences to `dental_migrator`.
3. Review the current schema and data for null ClinicId values, orphaned rows,
   and cross-clinic references. Back up and rehearse restore before changes.
4. Provision the 256-bit database-held RLS secret with
   `infra/postgres/provision-rls-secret.sh` after the application schema exists.
   The API key and database-held key must match; never overwrite an existing
   key implicitly. Use a separately approved key-rotation procedure.
5. Apply the additive plan/subscription schema migration, if not already deployed.
6. Apply the core tenant RLS migration as `dental_migrator`.
7. Apply the platform subscription RLS migration as `dental_migrator`; it creates the two-policy platform-only floor and the restricted Staff INSERT exception for clinic provisioning.
8. Apply the PowerSync trusted-device and sync-receipt migration as `dental_migrator`; it requires the signed tenant-context helpers from the core RLS migration.
9. Apply `20261122_audit_append_only.sql` as `dental_migrator` after the core, subscription and PowerSync migrations. It limits the runtime role to SELECT/INSERT on `Audit`, `PlatformAuditEvents` and `SyncOperationReceipts`.
10. Configure the API with `dental_app` only. Do not inject migrator or root
   credentials into the API deployment.
11. Confirm startup RLS guard success, direct SQL isolation tests, API tests,
   migration re-application/idempotence, backup/restore, and independent security review before clinical use.

The migrations use `ENABLE ROW LEVEL SECURITY` and `FORCE ROW LEVEL SECURITY` on every clinic-owned table, including trusted-device and sync-operation receipt records, the clinic directory, platform identity/audit, and platform plan/subscription tables. The runtime role is limited to SELECT/INSERT for `Audit`, `PlatformAuditEvents` and `SyncOperationReceipts`; UPDATE, DELETE and TRUNCATE are denied. Across all protected tables, the runtime role also has no TRUNCATE, REFERENCES, TRIGGER or MAINTAIN privilege; TRUNCATE bypasses RLS. Each protected relation receives a PERMISSIVE policy scoped exactly to
`dental_app` and the trusted `dental_migrator` bootstrap/migration role, plus
a RESTRICTIVE floor scoped to `PUBLIC`; both enforce the same tenant predicate
(or platform-admin predicate). The API connects only as `dental_app`. Policies use transaction-local
`app.clinic_id` and `app.actor_role`; application requests must set them inside
a transaction. This is compatible with transaction-pooling connection reuse.

The SECURITY DEFINER functions pin `search_path = pg_catalog, public, pg_temp`
so temporary objects cannot shadow unqualified relations or types.

If foreign-key validation fails, the transaction rolls back. Do not disable
constraints or bypass RLS to force the migration through. Identify and repair
legacy data under an approved maintenance plan, then retry.

This remains an engineering prototype. No real patient data, clinical rollout,
or public deployment is approved by this migration.

The subscription schema migration repairs both validated `ClinicSubscriptions` foreign keys when the table already exists; `CREATE TABLE IF NOT EXISTS` alone does not add missing constraints. The trusted-device migration adds composite clinic/user and clinic/device references, encrypted-secret envelope constraints and RLS floors. The final append-only migration protects clinical audit, platform audit and sync receipt history. The Development bootstrap, EF model, startup guard and direct PostgreSQL smoke test verify these boundaries.


## Phase 6 medication request migration

Apply this additive migration after the core tenant RLS, platform subscription RLS, PowerSync device-security and append-only audit migrations, using the dental_migrator connection only:

```bash
psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_phase6_medication_requests.sql
```

The migration creates tenant-scoped MedicationRequests, validates same-clinic Patient and Prescriber foreign keys, adds integrity checks and FORCE RLS, and grants dental_app only SELECT/INSERT plus lifecycle-column UPDATE. It does not grant DELETE, TRUNCATE or prescription-content UPDATE. Re-run the API startup guard and smoke_rls.py after applying it. This is a first prescription lifecycle slice, not clinical decision support or dispensing.

## Phase 6 treatment billing and appointment queue migrations

Apply both additive migrations after the core application schema and tenant RLS baseline. They alter existing RLS-protected relations only; they do not create new tenant-owned tables or add new RLS policies.

```bash
psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_treatment_invoice_linkage.sql
psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_appointment_queue_timestamps.sql
```

The treatment migration adds invoice linkage and billing timestamps to treatment-plan items, immutable issue timestamps to invoices/payments, a clinic-composite invoice foreign key and a billing-state check. The appointment migration adds check-in/check-out timestamps and a clinic/status/arrival index for the waiting-room queue. The API transaction filter provides the tenant RLS context; treatment invoicing explicitly requests SERIALIZABLE isolation through endpoint metadata (it must not open a nested EF transaction). Reapply both migrations in CI and retain the migration-idempotence log.

The invoice/receipt and waiting-room responses are limited projections. Invoice print data is marked provisional until Mauritanian tax configuration, invoice numbering, clinic legal identity and the accountant-approved PCM mapping are complete. These migrations do not implement a general ledger, cash close, bank reconciliation, supplier/AP, inventory valuation or tax reporting.

## PCM general-ledger migration

Apply after the tenant RLS baseline and the Phase 6 medication, treatment-billing and appointment-queue migrations:

```bash
psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_pcm_general_ledger.sql
```

The migration creates clinic-scoped fiscal periods, a PCM-versioned chart of accounts, journal entries and journal lines. It adds same-clinic composite foreign keys, FORCE RLS, restrictive PUBLIC policy floors, column-scoped runtime grants, append-only journal lines and database triggers that enforce draft-only creation, balanced posting, open-period/date checks, immutable posted entries, exact reversals and fiscal-period closure rules.

No account codes are seeded. The clinic's accountant must import/approve the applicable PCM version and account mapping; PCM 96 is a starting reference, not an assertion that every code remains current. Journal postings are manual at this stage: invoices, payments, purchases and stock movements are not yet automatically posted to the GL. The trial balance and preliminary class-based P&L/balance-sheet account reports must not be represented as final statutory statements until account grouping, opening balances, closing entries and local review are implemented.
