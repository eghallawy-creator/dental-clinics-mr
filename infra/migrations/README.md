# Production schema and isolation migrations

The EF Core migrations in `backend/Dental.Api/Migrations` replace `EnsureCreated`
for a new persistent database. They contain a generated schema baseline and a frozen,
reviewable SQL security migration. The latter enables **FORCE RLS on 23 relations**,
with one application/migrator policy and one restrictive PUBLIC floor per relation.
The earlier count of 18 excluded device receipts, medical files, waitlist and refunds.

Run migrations from the reviewed application binary during a maintenance window;
the serving API never applies them at startup. Keep all credentials in the secret
manager and use synthetic fixtures for rehearsal. The migration account and API
account are deliberately separate.

1. As the PostgreSQL bootstrap administrator, run `infra/postgres/init/01-roles.sh`.
   It creates `dental_migrator`, `dental_app`, and a NOLOGIN definer role, installs
   pgcrypto, and removes public schema creation rights.
2. Set `ConnectionStrings__Migrator` to the `dental_migrator` connection. Apply the
   structural baseline: `dotnet Dental.Api.dll --migrate-db InitialSchema`.
3. Run `infra/postgres/provision-rls-secret.sh` as the bootstrap administrator. Set
   a randomly generated 32-byte `DENTAL_RLS_HMAC_KEY` in the database and API secret
   manager. Existing keys cannot be implicitly overwritten by this script.
4. Apply isolation: `dotnet Dental.Api.dll --migrate-db`.
5. Start the API with **only** the `dental_app` runtime connection, then require
   `/health/ready`, direct SQL isolation tests, HTTP role/tenant tests and backup
   restoration evidence to pass before release. The startup guard rejects missing
   tables, missing RLS, unsafe API ownership/roles and unapproved definer entry points.

No real credentials, signing keys or patient data are embedded in migration files.
EF CLI schema generation uses `DesignTimeDentalDbFactory` and the migrator connection;
it does not initialize HTTP services or require a JWT signing key.

## Rollback and existing databases

`--migrate-db InitialSchema --allow-destructive-rollback` removes runtime grants and
security entry points while **retaining FORCE RLS without policies**. Clinical rows
remain in place and the API cannot read them. Reapply the latest migration to resume
service. This intentional fail-closed downgrade requires an outage.

`--migrate-db 0 --allow-destructive-rollback` drops application tables and their data.
Rehearse this only on an expendable database, or perform a separately approved restore
from a verified backup. The externally provisioned RLS key table is retained. Migration
history, database roles, HMAC secret provisioning and backup retention are separate
operational responsibilities.

Databases originally created with `EnsureCreated` have no EF history. Do not run the
baseline against them and do not stamp a migration as applied without a schema review.
Restore a copy into a rehearsal environment, compare schema/constraints/indexes and
perform a reviewed data migration into the new baseline. No existing production schema
or medical records were available in this task to validate that conversion.

`sh scripts/drill_migrations.sh` creates a temporary synthetic database, verifies
missing-key rejection is atomic, applies both migrations, checks all 46 policies,
downgrades without exposing data, verifies fixture preservation, exercises a full
schema rollback, and reapplies from zero. It deletes only its generated drill database.

Historical SQL files remain available for review and older development environments.
The EF security migration freezes their reviewed contents; future changes require a
new EF migration rather than silently changing an applied migration.
