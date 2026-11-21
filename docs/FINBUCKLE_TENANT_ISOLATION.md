# Finbuckle tenant isolation — implementation notes

Status: **draft feature branch, synthetic/API CI required; not production-approved.**

## Package selection

The user-supplied `Finbuckle.MultiTenant-HEAD` source archive identifies itself
as a .NET 11 development line and references Microsoft EF Core 11.0.0. Our API
targets .NET 10, so the HEAD source was **not copied or built into this app**.

Instead the API references the published .NET 10 compatible packages:

- `Finbuckle.MultiTenant.AspNetCore 10.2.0`
- `Finbuckle.MultiTenant.EntityFrameworkCore 10.2.0`

The EF Core design and test providers are aligned to 10.0.15. Npgsql EF Core
10.0.4 supports EF Core 10.0.x. The package uses Apache-2.0; its license text is
included at `third_party/licenses/FINBUCKLE_APACHE_2.0.txt`.

Upstream NuGet metadata states the Open Source Maintenance Fee introduced for
the .NET 11 line does not apply to v10. Recheck licensing before any major
upgrade; this note is not legal advice.

## How request tenant identity is established

1. The API's default JWT Bearer authentication scheme validates the signed
   access token.
2. Finbuckle's ClaimStrategy reads only the signed `clinic_id` claim. The
   middleware is placed before `UseAuthentication`; ClaimStrategy invokes the
   configured authentication handler to inspect the bearer token.
3. `ClinicTenantStore` parses the GUID and confirms the corresponding row
   exists in the authoritative, unscoped `Clinics` directory.
4. Finbuckle binds the resolved tenant to the request-scoped `DentalDb`.
5. The existing online staff check still verifies that `sub`, `clinic_id`,
   active status and role match a current Staff row before the request proceeds.

No request header, query string or URL path can select a different clinic.
The clinic directory is read-only through this resolver; tenant lifecycle
operations remain the responsibility of the clinic domain.

## Database compatibility

The existing schema uses a `ClinicId` column on each clinic-owned table.
Finbuckle's EF Core filter expects a property named `TenantId`.

To avoid adding or renaming production columns in this step:

- Each clinic-owned EF entity now has a mapped `TenantId` property.
- EF maps that property to the existing PostgreSQL column name `ClinicId`.
- A `[NotMapped]` `ClinicId` alias preserves existing object-initializer and
  application-level compatibility.
- `TenantId` is hidden from JSON responses.
- All EF predicates and indexes use the mapped `TenantId` property.
- The Finbuckle global query filter is applied to StaffUser, Patient, Visit,
  DentalChair, Appointment, Invoice, Payment, AuditEvent, MedicalAlert,
  ToothFinding, TreatmentPlanItem, LabCase and SyntheticPatientImage.
- `Clinic` is the shared tenant directory root and is explicitly not
  tenant-filtered.

The existing physical `ClinicId` column is retained. This feature does not
rename it or add a second tenant column. This is not a substitute for a future
reviewed baseline migration and schema-drift check.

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
- An unresolved tenant returns zero clinic-owned rows while the Clinic
  directory remains visible to the resolver.
- New records are stamped with the current tenant; mismatched tenant writes
  are rejected.
- Store tests verify that only existing Clinic directory rows resolve.
- Existing PostgreSQL API smoke tests already exercise cross-clinic access
  denial across patients, visits, billing, images, alerts, odontogram, plans,
  laboratory orders, appointments, scheduling resources, staff and audit.

GitHub Actions must pass on this branch before this work is considered tested.

## Remaining security/release gates

- Review every `IgnoreQueryFilters()` and any raw SQL, Dapper or external query
  that can bypass EF filters.
- Test the actual PostgreSQL SQL emitted by EF, not only EF InMemory behavior.
- Run cross-tenant penetration tests and verify composite foreign-key integrity
  for PatientId/InvoiceId/AppointmentId references.
- Add a reviewed migration baseline and schema-drift tests before production.
- Verify tenant-scoped background jobs and any future worker/service accounts.
- Review clinic deletion, suspension, backups/restores and data-retention rules.
- No real patient data, production deployment or merge to `main` without
  explicit owner approval.
