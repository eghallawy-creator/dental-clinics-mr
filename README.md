# Dental Clinics MR — منصة إدارة عيادات الأسنان

**Status: engineering prototype. DO NOT USE REAL PATIENT DATA.**

Planned dental practice management platform for Mauritania: ~200 clinics, five staff accounts/clinic, patient records, appointments, dental visits, accounting, future secure device sync and consent-based inter-clinic record exchange.

## Structure
- backend/Dental.Api: .NET 10 + PostgreSQL, JWT authentication, tenant-scoped APIs and role policies.
- apps/clinic_app: Flutter demo for Windows/Android/iOS (requires generating native scaffolds).
- infra/compose.yaml: local PostgreSQL demo.
- docs/: architecture, security and development roadmap.

## Run backend locally using synthetic data only
1. Install .NET SDK 10 and Docker.
2. Copy .env.example to .env and replace every placeholder with random, unique credentials.
3. Run: docker compose --env-file .env -f infra/compose.yaml up -d
4. Export all environment variables from .env into your shell (compose does NOT export them for dotnet).
5. Run: dotnet run --project backend/Dental.Api -- --bootstrap-demo
6. POST /api/v1/auth/login with the demo email and password. Include Authorization: Bearer <token> for protected endpoints.
7. See docs/API.md for requests and permissions.

## Limitations
This is NOT a production EHR. Demo bootstrap and automatic schema creation are Development-only. Production EF migrations, all-user provisioning, five-account enforcement, MFA, device revocation, encrypted offline clinical storage, end-to-end sync, consent, robust accounting, real backup drills, data-retention rules and security review are NOT complete. Never put real patient identities or clinical files here. Inter-clinic sharing is intentionally disabled. No public deployment is configured.
