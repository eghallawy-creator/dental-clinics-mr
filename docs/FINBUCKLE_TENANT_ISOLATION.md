# Finbuckle tenant isolation and PostgreSQL RLS

Status: **implemented on a review branch; do not merge or use with real patient data until CI, migration review and independent security sign-off pass.**

## Application-level tenant resolution

- Backend target remains .NET 10 with Finbuckle.MultiTenant 10.2.0 and EF Core 10.
- Finbuckle resolves only the signed JWT `clinic_id` claim. The request-time
  `ClinicTenantStore` confirms a clinic exists; it never accepts a client
  header, query parameter or route value as the tenant selector.
- Existing PostgreSQL `ClinicId UUID` columns are preserved. The mapped
  Finbuckle `TenantId` string uses the existing column through the current
  EF value converter.
- Global query filters remain useful application defense in depth. They are
  not treated as the database security boundary.

## Database-level tenant boundary

The migration
`infra/migrations/20261121_postgres_rls_tenant_isolation.sql` adds PostgreSQL
RLS to:

- 13 clinic-owned relations: Staff, Patients, Visits, DentalChairs,
  Appointments, Invoices, Payments, Audit, MedicalAlerts, ToothFindings,
  TreatmentPlanItems, LabCases and SyntheticPatientImages.
- The shared Clinics directory.
- PlatformAdmins and PlatformAuditEvents.

All are configured with both `ENABLE ROW LEVEL SECURITY` and
`FORCE ROW LEVEL SECURITY`. Clinic-owned policies compare the UUID
`ClinicId` to `dental_current_clinic_id()`; no setting or an empty setting
returns NULL and therefore matches no clinic rows. Platform identity and audit
policies require transaction-local `app.actor_role=platform_admin`.
The clinic directory permits a clinic to resolve only its own row; only the
platform role may write directory metadata.

Every authenticated API endpoint is attached to the `/api/v1` route-group
filter. The filter:

1. Starts one EF transaction for the request.
2. Sets `app.clinic_id` and `app.actor_role` with parameterized
   `set_config(..., true)` (transaction-local, equivalent to SET LOCAL).
3. Revalidates the active staff/platform identity and clinic status inside
   that transaction.
4. Executes the endpoint handler and commits before the result body is sent.
5. Rolls back non-success results and maps serialization conflicts to HTTP 409.

Staff provisioning, appointment booking and payment posting request
SERIALIZABLE isolation. The EF command interceptor rejects database commands
outside a transaction. The clinic directory resolver opens a narrowly scoped
transaction and sets only the requested clinic identifier.

## PostgreSQL roles and privileged entry points

- `dental_root`: provisioning only.
- `dental_migrator`: schema/table owner and migration login.
- `dental_app`: runtime login; not owner, not SUPERUSER, not BYPASSRLS, no
  schema CREATE, and no membership in privileged roles.
- `dental_auth_definer`: NOLOGIN BYPASSRLS role with column-level SELECT only.
  It owns three fixed-search-path SECURITY DEFINER functions:
  - one staff lookup by exact normalized email, including only the linked clinic's
    active/suspended status;
  - one platform-admin lookup by exact normalized email;
  - one grouped active-staff count function, which returns data only for the
    platform-admin transaction role;
  - one boolean tenant-context validator; and
  - one boolean secret-presence validator. Neither validation function exposes
    the signing key or any tenant data.

The API does not use `IgnoreQueryFilters()` for login or platform reporting.
The only cross-tenant results are the narrow authentication rows and grouped
counts returned by these reviewed functions. The startup guard rejects any
additional executable SECURITY DEFINER function owned by a superuser or
BYPASSRLS role, unknown ClinicId-bearing tables, unsafe role flags, missing RLS,
extra policies, or a changed policy expression.

## Referential isolation

The migration adds composite unique indexes and foreign keys containing both
`ClinicId` and the referenced row ID. This prevents clinic A from linking a
visit, appointment, invoice, payment, audit event, lab case, alert, odontogram
finding, treatment-plan item or synthetic image to clinic B's patient, staff,
chair or invoice.

Foreign keys are added `NOT VALID` then validated in the same transaction.
Existing cross-clinic or orphaned references cause the migration to fail
without partial application.

## Verification

The API smoke workflow provisions separate database roles, creates the
synthetic schema with the migrator, applies the RLS migration, then runs:

- Existing two-clinic HTTP/API tests.
- Direct PostgreSQL tests for no-context denial, cross-tenant reads, spoofed
  inserts, composite foreign-key rejection, FORCE RLS on the table owner,
  transaction-local setting reset, platform-table isolation and approved
  SECURITY DEFINER functions.
- A static check rejecting new `IgnoreQueryFilters()` and `FromSqlRaw()`
  usage in the API source.

This does not replace independent penetration testing, data migration review,
backup/restore drills, MFA, refresh-token rotation, encrypted offline storage,
consent workflows or legal/privacy approval.
