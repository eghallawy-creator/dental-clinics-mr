# Security and medical data

**Engineering prototype only. Do not use real patient data.**

## Database isolation

The API uses Finbuckle claim-based tenant resolution and EF Core query filters,
plus PostgreSQL row-level security as the database boundary. The reviewed
migration is `infra/migrations/20261121_postgres_rls_tenant_isolation.sql`.

- Each protected table uses `ENABLE ROW LEVEL SECURITY` and
  `FORCE ROW LEVEL SECURITY`.
- Each table has a PERMISSIVE policy granted only to `dental_app`, plus a
  RESTRICTIVE tenant/platform floor for `PUBLIC`. The floor prevents a future
  permissive policy from widening access beyond the tenant boundary.
- Clinic-owned policies compare the existing UUID `ClinicId` column to a
  transaction-local `app.clinic_id` value.
- The shared clinic directory permits a clinic to resolve only its own row.
  Platform administrators can view/update clinic metadata, but not clinical rows.
- PlatformAdmins and PlatformAuditEvents require the
  transaction-local `app.actor_role=platform_admin`.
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
- `dental_auth_definer`: NOLOGIN BYPASSRLS; column-level reads and five
  fixed-search-path SECURITY DEFINER functions for HMAC context validation,
  secret-presence checks, exact-email login lookup and platform-only grouped
  staff counts. Their search path pins `pg_temp` last.

The API startup guard checks role flags, object ownership, the exact
PERMISSIVE/RESTRICTIVE policy structure, unknown ClinicId-bearing tables, and
the allowlist of executable SECURITY DEFINER functions. It refuses to serve
traffic if these checks drift.

CI additionally runs the pinned pgrls auditor against the disposable PostgreSQL
17 database. It lints the live catalog and runs Z3 cross-tenant SELECT and
write proofs using `public.dental_current_clinic_id` as the project auth helper.
The direct HMAC-aware PostgreSQL smoke tests remain authoritative for the
application's custom transaction context.

## Medical file storage prototype

The stacked review branch adds a development-only SeaweedFS S3 path:

- S3 credentials are backend-only; mobile/web clients never receive object keys or presigned URLs.
- `MedicalFiles` metadata is clinic-scoped, protected by Finbuckle filters, composite patient/staff foreign keys, PostgreSQL FORCE RLS and the startup policy guard.
- The API checks a signed clinic identity, current staff status, patient membership, file signature and a 64 MiB maximum; it stores random opaque object keys and metadata-only audit events.
- Before S3 persistence, the backend sends each upload to ClamAV over the clamd INSTREAM protocol. Only an explicit `OK` verdict is accepted; `FOUND` returns 422 and scanner outage, timeout or malformed responses fail closed with 503. CI includes a harmless EICAR test fixture, but runtime execution is pending because GitHub Actions runners are not currently allocated.
- ClamAV is configured with an 80 MiB stream/file limit, 128 MiB scan limit, 5-second connection deadline and separate 180-second scan deadline. The local lab disables concurrent signature reload to reduce peak memory; scans may pause briefly during reload and the API fails closed. The development TCP port is loopback-only. ClamAV TCP is unencrypted; production must use a private service network or protected local socket/proxy, never a public or untrusted network.
- S3 writes request SSE-S3 AES256, and the API rejects write/read operations unless SeaweedFS confirms AES256 in the response. The lab injects a persistent KEK and wrapping passphrase from an ignored local file; production must use managed secret/KMS custody and a tested key-recovery/rotation plan.
- Medical-file list/upload/download require HTTPS except Development requests whose Host and remote peer are both loopback. List/upload/download metadata responses are no-store. Upload buffers are zeroed on all return paths; download buffers and transfer slots are retained only until response completion and then released/zeroed.
- Downloads are authorized through metadata before object reads and verified against stored size and SHA-256. Upload compensation is registered before S3 PUT. It runs for definite pre-commit failures and known PostgreSQL serialization/deadlock aborts. If a generic connection/commit failure leaves the database commit outcome ambiguous, the object is deliberately retained rather than risk deleting a committed medical file; durable orphan reconciliation is still required.

This is not production security: magic-byte checks plus antivirus do not provide deep file parsing, safe PDF sanitization or EXIF/DICOM de-identification; production TLS S3 deployment, restricted service-account policy, durable orphan reconciliation, retention/deletion, object+database backup drills and encrypted offline cache are not complete. Do not use real patient files.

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
