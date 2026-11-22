# PostgreSQL roles and migrations

The API now requires PostgreSQL row-level security (RLS). Do not start the API
with the root or migration login. Use distinct roles:

- `dental_root`: PostgreSQL provisioning only; never configured in the API.
- `dental_migrator`: owns schema objects and applies reviewed migrations.
- `dental_app`: runtime API login; no SUPERUSER, BYPASSRLS, table ownership,
  schema CREATE, or membership in either privileged role.
- `dental_auth_definer`: NOLOGIN BYPASSRLS role. It owns only five reviewed
  SECURITY DEFINER functions and has column-level SELECT on authentication
  fields and the RLS signing secret needed by those functions.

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
6. Apply the base RLS migration as `dental_migrator`:
   `psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261121_postgres_rls_tenant_isolation.sql`.
7. Apply the platform subscription schema and its platform-only RLS migration, in this order:
   `psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_platform_subscription_management.sql`
   then
   `psql "$MIGRATOR_DATABASE_URL" -v ON_ERROR_STOP=1 -f infra/migrations/20261122_postgres_rls_subscription_tables.sql`.
8. Bootstrap synthetic clinic owners and the platform operator:
   `dotnet run --project backend/Dental.Api -- --bootstrap-demo`, then
   `dotnet run --project backend/Dental.Api -- --bootstrap-platform-admin`.
9. Start the API using only `ConnectionStrings__Default` (dental_app).

The Development bootstrap command is not a production migration runner. It is
available only with `ASPNETCORE_ENVIRONMENT=Development` and
`DENTAL_DEMO_SCHEMA=true`.

## Controlled deployment

Before applying this migration to any database with data:

1. Take a consistent PostgreSQL backup and verify a restore into an isolated database.
2. Provision the roles as a database administrator. Run the role script only
   after reviewing existing ownership; it transfers public-schema tables and
   sequences to `dental_migrator`.
3. Review the current schema and data for null ClinicId values, orphaned rows,
   and cross-clinic references. Back up and rehearse restore before changes.
4. Provision the 256-bit database-held RLS secret with
   `infra/postgres/provision-rls-secret.sh` after the application schema exists.
   The API key and database-held key must match; never overwrite an existing
   key implicitly. Use a separately approved key-rotation procedure.
5. Apply the SQL file as `dental_migrator` during a controlled maintenance
   window. It is additive and preserves existing UUID `ClinicId` columns.
6. Configure the API with `dental_app` only. Do not inject migrator or root
   credentials into the API deployment.
7. Confirm startup RLS guard success, direct SQL isolation tests, API tests,
   backup/restore, and independent security review before clinical use.

The migration uses `ENABLE ROW LEVEL SECURITY` and `FORCE ROW LEVEL SECURITY`
on every clinic-owned table, the clinic directory, and platform identity/audit
tables. Each protected relation receives a PERMISSIVE policy scoped to
`dental_app` and a RESTRICTIVE floor scoped to `PUBLIC`; both enforce the same
tenant predicate (or platform-admin predicate). Policies use transaction-local
`app.clinic_id` and `app.actor_role`; application requests must set them inside
a transaction. This is compatible with transaction-pooling connection reuse.

The SECURITY DEFINER functions pin `search_path = pg_catalog, public, pg_temp`
so temporary objects cannot shadow unqualified relations or types.

If foreign-key validation fails, the transaction rolls back. Do not disable
constraints or bypass RLS to force the migration through. Identify and repair
legacy data under an approved maintenance plan, then retry.

This remains an engineering prototype. No real patient data, clinical rollout,
or public deployment is approved by this migration.


The runtime startup guard requires `SubscriptionPlans` and `ClinicSubscriptions` to exist with FORCE RLS and both permissive and restrictive platform-admin policies. Clinic identities cannot query or mutate these relations. Clinic provisioning requires INSERT on `Clinics`, constrained by the clinic-directory RLS WITH CHECK policy.
