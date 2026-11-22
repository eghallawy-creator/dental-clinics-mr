# Security and medical data

**Engineering prototype only. Do not use real patient data.**

## Database isolation

The API uses Finbuckle claim-based tenant resolution and EF Core query filters,
plus PostgreSQL row-level security as the database boundary. The RLS boundary is installed by the ordered migrations:
- `20261121_postgres_rls_tenant_isolation.sql` for clinic-owned clinical data and platform identity/audit.
- `20261122_platform_subscription_management.sql` for the plan and subscription schema.
- `20261122_platform_subscription_rls.sql` for platform-only access to plans/subscriptions and safe first-owner provisioning.

- Each clinic-owned table uses `ENABLE ROW LEVEL SECURITY` and
  `FORCE ROW LEVEL SECURITY`.
- Policies compare the existing UUID `ClinicId` column to a transaction-local
  `app.clinic_id` value.
- The shared clinic directory permits a clinic to resolve only its own row.
  Platform administrators can view/update clinic metadata, but not clinical rows.
- PlatformAdmins, PlatformAuditEvents, SubscriptionPlans and ClinicSubscriptions require a valid signed platform-admin context.
- Platform admins can insert a clinic's first Staff owner during provisioning, but the Staff policy does not permit them to read, update or delete cross-clinic Staff rows. A narrow SECURITY DEFINER function checks whether an exact email already exists without returning identity or credential data.
- Composite foreign keys include ClinicId, preventing cross-clinic references
  even when an attacker supplies a valid ID belonging to another clinic.

Every authenticated API route starts one transaction, sets tenant and role
context with parameterized transaction-local settings, revalidates the account,
and commits before the HTTP result is written. A DbCommandInterceptor rejects
EF commands outside a transaction. SERIALIZABLE isolation is retained for
staff provisioning, appointments and payments.

## Database roles

- `dental_root`: database provisioning only.
- `dental_migrator`: owns schema objects and applies migrations.
- `dental_app`: runtime login only; no SUPERUSER, BYPASSRLS, ownership,
  schema CREATE or membership in privileged roles.
- `dental_auth_definer`: NOLOGIN BYPASSRLS; column-level reads and six
  fixed-search-path SECURITY DEFINER functions for exact-email authentication,
  platform-only grouped staff counts and a boolean-only platform duplicate-email check.

The API startup guard checks role flags, object ownership, all protected tables
and policies, unknown ClinicId-bearing tables, and the allowlist of executable
SECURITY DEFINER functions. It refuses to serve traffic if these checks drift.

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
