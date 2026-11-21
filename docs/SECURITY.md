# Clinical-data security — release blockers

**NO REAL PATIENT DATA.** Current Flutter demo uses unencrypted SQLite and has no login. The backend is a prototype.

Present:
- JWT authentication (key via environment variable).
- Some role-restricted endpoints; tenant IDs extracted from signed JWTs.
- Version checking for patient updates, UUID deduplication on patient creation and payments.
- Basic mutation audit and per-IP login rate limit.

Required before clinical operation:
- MFA, invitations, verified identities and 5-account subscription enforcement.
- Session and device revocation (JWT alone cannot immediately revoke a disabled account).
- Encrypted local database and secure key handling on Windows/Android/iOS.
- Proven end-to-end sync, idempotent accounting, conflict handling, refunds and recovery.
- Database Row-Level Security, audit-on-read, tamper evidence and alerting.
- Backup/restore drills, encrypted object storage, penetration tests and CI integration tests.
- Patient consent, restricted sharing grants, legal data processing assessment in Mauritania.
- Healthcare professional review of workflows and retention requirements.
- TLS-only production, controlled CORS, least-privilege access, credential rotation.
- Never put patient details, secrets, clinical screenshots or images in GitHub Issues or logs.

Cross-clinic sharing and real deployment are intentionally blocked.
