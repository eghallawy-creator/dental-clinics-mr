# Security and medical data

**Engineering prototype only. Do not use real patient data.**

## Database isolation

The API uses Finbuckle claim-based tenant resolution and EF Core query filters,
plus PostgreSQL row-level security as the database boundary. The ordered RLS boundary uses:
- `20261121_postgres_rls_tenant_isolation.sql` for clinical tables and platform identity/audit.
- `20261122_platform_subscription_management.sql` for the plan/subscription schema.
- `20261122_platform_subscription_rls.sql` for platform-only plan/subscription access and restricted first-owner provisioning.
- `20261122_powersync_device_security.sql` for tenant-isolated trusted devices and append-only sync receipts.
- `20261122_audit_append_only.sql` for append-only clinical/platform audit history and receipt permissions.

- Each protected table uses `ENABLE ROW LEVEL SECURITY` and
  `FORCE ROW LEVEL SECURITY`.
- Each table has a PERMISSIVE policy granted only to `dental_app` and the
  trusted `dental_migrator` bootstrap/migration login, plus a RESTRICTIVE
  tenant/platform floor for `PUBLIC`. The floor prevents a future permissive
  policy from widening access beyond the tenant boundary. The API never uses
  the migrator login.
- Clinic-owned policies compare the existing UUID `ClinicId` column to a
  transaction-local `app.clinic_id` value.
- The shared clinic directory permits a clinic to resolve only its own row.
  Platform administrators can view/update clinic metadata, but not clinical rows.
- PlatformAdmins, PlatformAuditEvents, SubscriptionPlans and ClinicSubscriptions require a valid signed platform-admin context bound in PostgreSQL to the reserved all-zero platform tenant ID; a platform_admin role signed for an ordinary clinic ID is rejected.
- Platform admins may INSERT a first clinic owner during provisioning, but the Staff policy's USING predicate remains clinic-scoped, so platform admins cannot SELECT, UPDATE or DELETE cross-clinic Staff rows. Boolean-only SECURITY DEFINER functions check duplicate email and first-owner eligibility; the latter requires a transaction-local target clinic and no existing Staff row.
- Composite foreign keys include ClinicId, preventing cross-clinic references
  even when an attacker supplies a valid ID belonging to another clinic.

Every authenticated API route starts one transaction, sets tenant and role
context with parameterized transaction-local settings, revalidates the account,
and commits before the HTTP result is written. A DbCommandInterceptor rejects
EF commands outside a transaction. SERIALIZABLE isolation is retained for
staff and clinic provisioning, subscription assignment/cancellation, appointments and payments.

## Database roles

- `dental_root`: database provisioning only.
- `dental_migrator`: owns schema objects and applies migrations.
- `dental_app`: runtime login only; NOINHERIT, no SUPERUSER, BYPASSRLS,
  CREATEDB, CREATEROLE or REPLICATION, no database/schema CREATE, no object
  ownership, no outbound memberships and no non-superuser role may assume it.
- `dental_migrator`: NOINHERIT migration login with no elevated cluster
  attributes; its only outbound membership is SET-only access to
  `dental_auth_definer` for reviewed function ownership changes, and no
  non-superuser role may assume the migrator login.
- `dental_auth_definer`: NOLOGIN, NOINHERIT, BYPASSRLS; it owns no tables or
  sequences, has table-level SELECT only on `DentalRlsSecrets`, and has only the
  exact required SELECT columns on `Staff`, `Clinics` and `PlatformAdmins`.
  It has no other table, column or sequence privileges. Seven fixed-search-path
  SECURITY DEFINER functions use this role for HMAC context validation,
  secret-presence checks, exact-email login lookup, platform-only grouped staff
  counts and boolean-only provisioning checks. Their search path pins `pg_temp` last.

The API startup guard checks role flags and both inbound and outbound role
memberships, database/schema creation rights, object ownership, the exact
PERMISSIVE/RESTRICTIVE policy structure, unknown ClinicId-bearing tables,
exact SECURITY DEFINER search paths, append-only privileges, and that only
the migration owner and fixed-purpose definer can read the RLS signing secret. The runtime role must have only SELECT/INSERT on
`Audit`, `PlatformAuditEvents` and `SyncOperationReceipts`; UPDATE, DELETE,
TRUNCATE, REFERENCES, TRIGGER and MAINTAIN are denied. It refuses to serve
traffic if these checks drift. The runtime role is also denied TRUNCATE,
REFERENCES, TRIGGER and MAINTAIN on every protected relation; in particular,
TRUNCATE bypasses row-level security and is never granted to the API.

CI additionally runs the pinned pgrls auditor against the disposable PostgreSQL
17 database. It lints the live catalog, runs Z3 anonymous-read, cross-tenant
SELECT/write and view-reachability proofs, probes the live PostgreSQL policies,
and retains a role-access matrix for `dental_app` and `dental_migrator`.
The proof gate requires all 20 protected tables to be present, rejects every
LEAK, and permits UNVERIFIED results only for the explicitly reviewed
platform-admin-only policies and the signed first-owner Staff write exception;
any new unverified tenant table fails CI. Escalation and view reachability run
in strict mode. The direct HMAC-aware PostgreSQL smoke tests remain authoritative
for the application's custom transaction context. CI reapplies the complete
ordered security migration set to the same PostgreSQL 17 database to prove
idempotence, then retains smoke-test, Z3, probe and role-matrix reports as
downloadable artifacts.

## Still required before clinical use

- Production EF migration baseline, schema-drift control and reviewed rollout/rollback.
- Independent threat model, penetration testing and database privilege review.
- MFA, refresh-token rotation, device revocation and hardened secrets management.
- Encrypted offline clinical storage (SQLCipher or equivalent), key lifecycle and backup/restore drills.
- Consent/revocation for any permitted inter-clinic sharing; sharing remains disabled.
- Legal/privacy review with Mauritania's data-protection authority, hosting-location
  assessment, retention and incident-response procedures.
- Clinical governance and explicit release approval.

The current Flutter app remains online-only. Secure token storage does not encrypt
the clinical database. Never publish real identities, diagnoses, photographs,
radiographs, credentials or medical documents in a demo.
