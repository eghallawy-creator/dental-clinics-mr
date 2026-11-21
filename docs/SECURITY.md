# Security and medical data

**Prototype only. Do not use real patient data.**

Already present: .NET Identity password hashing, JWT validation, endpoint role checks, clinic-scoped database queries, login throttling, metadata-only audit events, patient revision checks, patient/payment idempotency. This draft branch adds Finbuckle 10.2.0 claim-based tenant resolution and EF Core global query filters to 13 clinic-owned entity types while preserving the existing ClinicId PostgreSQL column. The resolver trusts only the signed JWT clinic_id claim, checks the Clinic directory, and retains the active-staff/role revalidation middleware. The Flutter app stores its short-lived access token in flutter_secure_storage (Android Keystore-backed encryption, Apple Keychain, and platform-specific secure storage on supported desktop targets), verifies it with /api/v1/me on startup, and clears it on logout or HTTP 401.

Platform control-plane prototype: a separate platform-admin identity and JWT scope can view clinic-directory metadata and aggregate active-account counts, suspend/reactivate clinics with a reason, and read platform audit metadata. It cannot read clinic-owned records. A suspended clinic is blocked both at login and on every existing authenticated request. The reserved all-zero tenant ID is accepted only for platform-admin tokens and maps to no Clinic row. One explicit `IgnoreQueryFilters()` query groups active staff by tenant and returns counts only.

Not yet complete: production platform-admin provisioning and recovery, MFA, refresh-token rotation, device revocation, encrypted offline clinical database (SQLCipher or equivalent), comprehensive audit coverage, backup/restore drills, production EF migrations, consent flow, granular sharing, independent penetration testing, deployment secrets management, privacy notices and compliance approvals. Finbuckle integration still requires CI confirmation, PostgreSQL-level tests, a complete audit of IgnoreQueryFilters/raw SQL paths, cross-tenant foreign-key review and independent security assessment. Secure token storage protects the token at rest; it does not encrypt patient data in SQLite or provide offline clinical authorization.

Before real clinical usage:
1. Confirm requirements with Mauritania's Autorité de Protection des Données à caractère Personnel, including interconnection of health files and location of hosting.
2. Add explicit documented patient consent and revocation for every permitted cross-clinic disclosure.
3. Audit every cross-tenant query and role policy, including malicious staff and stolen-device scenarios. Review every IgnoreQueryFilters call, raw SQL path, background job and cross-tenant foreign key; global filters are defense in depth, not a replacement for authorization.
4. Implement encrypted native device storage, hardened transport, key rotation and backups.
5. Run automated clinic-isolation tests, threat model, security assessment and restoration drills.
6. Obtain independent legal and clinical review; document incident response and data retention.

Do not publish a public demo with real names, photos, diagnoses, credentials, radiographs or medical documents.
