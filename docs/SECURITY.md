# Security and medical data

**Prototype only. Do not use real patient data.**

Already present: .NET Identity password hashing, JWT validation, endpoint role checks, clinic-scoped database queries, login throttling, metadata-only audit events, patient revision checks, patient/payment idempotency. The Flutter app stores its short-lived access token in flutter_secure_storage (Android Keystore-backed encryption, Apple Keychain, and platform-specific secure storage on supported desktop targets), verifies it with /api/v1/me on startup, and clears it on logout or HTTP 401.

Not yet complete: refresh-token rotation, MFA, device revocation, encrypted offline clinical database (SQLCipher or equivalent), comprehensive audit coverage, backup/restore drills, production EF migrations, consent flow, granular sharing, independent penetration testing, deployment secrets management, privacy notices and compliance approvals. Secure token storage protects the token at rest; it does not encrypt patient data in SQLite or provide offline clinical authorization.

Before real clinical usage:
1. Confirm requirements with Mauritania's Autorité de Protection des Données à caractère Personnel, including interconnection of health files and location of hosting.
2. Add explicit documented patient consent and revocation for every permitted cross-clinic disclosure.
3. Audit every cross-tenant query and role policy, including malicious staff and stolen-device scenarios.
4. Implement encrypted native device storage, hardened transport, key rotation and backups.
5. Run automated clinic-isolation tests, threat model, security assessment and restoration drills.
6. Obtain independent legal and clinical review; document incident response and data retention.

Do not publish a public demo with real names, photos, diagnoses, credentials, radiographs or medical documents.
