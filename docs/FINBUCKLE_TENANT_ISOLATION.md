# Finbuckle tenant isolation — implementation notes

Status: **draft feature branch; CI and security review are release gates.**

## Package and API compatibility

The user-supplied Finbuckle HEAD archive was not copied into this app: its
source/API shape and target framework do not match the published package chosen
for our .NET 10 backend.

The API references the published .NET 10 packages:

- `Finbuckle.MultiTenant.AspNetCore 10.2.0`
- `Finbuckle.MultiTenant.EntityFrameworkCore 10.2.0`

Finbuckle 10.2 uses the non-generic API: `TenantInfo`, `IMultiTenantStore<TenantInfo>`
and `MultiTenantDbContext`. Its tenant identifier is a string. The API also
aligns EF Core Design and the InMemory test provider to 10.0.15; Npgsql EF Core
10.0.4 supports EF Core 10.0.x.

The package is Apache-2.0; the full license text is included at
`third_party/licenses/FINBUCKLE_APACHE_2.0.txt`. Upstream documentation states
the .NET 11/v11+ Open Source Maintenance Fee does not apply to v10. Recheck
current terms before any major upgrade; this note is not legal advice.

## How request tenant identity is established

1. The API's default JWT Bearer authentication scheme validates the signed
   access token.
2. Finbuckle's ClaimStrategy reads only the signed `clinic_id` claim. The
   `UseMultiTenant()` middleware is placed before `UseAuthentication()`, as
   required by Finbuckle. ClaimStrategy obtains the principal through the
   configured authentication handler.
3. `ClinicTenantStore` parses the GUID claim and confirms that the clinic row
   exists in the authoritative, unscoped `Clinics` directory.
4. Finbuckle binds the resolved tenant to the request-scoped `DentalDb` via
   `IMultiTenantContextAccessor`.
5. The existing online staff check still verifies that `sub`, `clinic_id`,
   active status and role match a current Staff row before the request proceeds.

No request header, query string or URL path can select a different clinic.
The clinic directory is read-only through this resolver; tenant lifecycle
operations remain the responsibility of the clinic domain.

## Database compatibility: string tenant key over existing UUID column

Finbuckle 10.2 uses a string `TenantInfo.Id` and a string `TenantId` property.
The existing PostgreSQL schema stores `ClinicId` as UUID.

To avoid a second tenant column or a schema rename:

- Each clinic-owned EF entity has a mapped string `TenantId` property.
- A narrowly scoped EF `ValueConverter<string, Guid>` stores the canonical
  GUID string as a PostgreSQL UUID in the existing `ClinicId` column.
- The Finbuckle query filter compares string tenant IDs; EF converts the value
  to UUID when translating SQL against the existing column.
- A `[NotMapped]` Guid `ClinicId` alias preserves existing application
  object-initializers and JSON contracts.
- `TenantId` is hidden from JSON responses.
- All EF predicates and indexes use the mapped `TenantId` property.
- The Finbuckle global query filter is applied to StaffUser, Patient, Visit,
  DentalChair, Appointment, Invoice, Payment, AuditEvent, MedicalAlert,
  ToothFinding, TreatmentPlanItem, LabCase and SyntheticPatientImage.
- `Clinic` is the shared tenant directory root and is explicitly
  `IsNotMultiTenant()`.

The physical PostgreSQL `ClinicId` UUID column is retained. This step adds no
new tenant column and does not rename the existing column. The converter must
be verified by the PostgreSQL API smoke tests before it is considered safe.
This is not a substitute for a future reviewed baseline migration and
schema-drift check.

## Deliberate query-filter bypasses

There are only two intended `IgnoreQueryFilters()` paths:

- Login: email is globally unique, and the unauthenticated login request has no
  tenant claim yet. The query returns only the matching active Staff row and
  does not expose any clinic's patient/clinical data.
- Development bootstrap: checks whether the configured demo owner email
  already exists before creating the demo Clinic and its first Staff row.

Do not add `IgnoreQueryFilters()` to ordinary clinical or billing endpoints.
Every such exception requires security review and an automated test.

## Validation added

- EF InMemory tests seed two synthetic clinics and prove that reads return only
  the current tenant.
- A valid but unknown tenant sees zero clinic-owned rows while the Clinic
  directory remains visible to the resolver.
- New records are stamped with the current tenant; mismatched tenant writes
  are rejected.
- Store tests verify that only existing Clinic directory rows resolve.
- Existing PostgreSQL API smoke tests exercise cross-clinic access denial
  across patients, visits, billing, lab, images, alerts, odontogram, treatment
  plans, appointments, scheduling resources, staff and audit.

GitHub Actions must pass on the latest head of this PR before this work is
considered tested.

## Remaining security/release gates

- Review every `IgnoreQueryFilters()` and any raw SQL, Dapper or external query
  that can bypass EF filters.
- Verify that the string-to-Guid value converter emits and reads PostgreSQL
  UUIDs correctly for every tenant-owned table.
- Test actual PostgreSQL SQL and plans, not only EF InMemory behavior.
- Run cross-tenant penetration tests and verify composite foreign-key integrity
  for PatientId/InvoiceId/AppointmentId references.
- Add a reviewed migration baseline and schema-drift tests before production.
- Verify tenant-scoped background jobs and future worker/service accounts.
- Review clinic deletion, suspension, backups/restores and retention rules.
- No real patient data, production deployment or merge to `main` without
  explicit owner approval.
