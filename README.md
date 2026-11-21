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


## Flutter desktop/mobile prototype

The new Flutter project lives at `apps/clinic_app`. The current UI includes Arabic login, dashboard, patient list, patient registration, dental-visit notes, appointment list and invoice list. It is **online-only**; offline encrypted medical storage is not implemented.

Development setup (with the API running on a reachable test-only network):
1. Install Flutter stable and the Android/Windows/iOS platform toolchains appropriate for your machine.
2. In `apps/clinic_app`, run `flutter pub get` and `flutter test`.
3. Generate platform scaffolds with `flutter create . --platforms=android,ios,windows` (requires appropriate host SDKs).
4. Launch using `flutter run --dart-define=API_BASE_URL=http://127.0.0.1:5000` on the same development computer. For a physical phone, use a secured reachable test API URL; do not put sensitive data over HTTP or expose the demo server publicly.

## Automated checks

- `.github/workflows/backend-ci.yml`: .NET 10 build.
- `.github/workflows/flutter-ci.yml`: Flutter static analysis and widget/unit tests.
- `.github/workflows/api-smoke.yml`: synthetic PostgreSQL integration tests for two clinics, record isolation, financial idempotency, conflict detection, and five-user limit.

See `docs/API.md`, `docs/ARCHITECTURE.md`, `docs/SECURITY.md`, and `docs/ROADMAP.md`.

### Release rule

This branch is proposed as a draft PR for review; it is not a public launch. No merge to `main` or clinical deployment until explicit owner approval and security/legal sign-off.
