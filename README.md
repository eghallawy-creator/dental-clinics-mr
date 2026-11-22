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
6. For a synthetic platform operator, set DENTAL_PLATFORM_ADMIN_EMAIL and a unique 16+ character DENTAL_PLATFORM_ADMIN_PASSWORD, then run: dotnet run --project backend/Dental.Api -- --bootstrap-platform-admin
7. Clinic staff use POST /api/v1/auth/login; the platform operator uses POST /api/v1/platform/auth/login. Include Authorization: Bearer <token> for protected endpoints.
8. See docs/API.md and docs/KULVAR_PLATFORM_ADMIN_ADAPTATION.md for API routes and security boundaries.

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
- `.github/workflows/api-smoke.yml`: synthetic PostgreSQL/RLS and SeaweedFS S3 integration tests, including two-clinic medical-file upload/list/download isolation and SSE-S3.
- `.github/workflows/seaweedfs-lab-ci.yml`: SeaweedFS synthetic S3 encrypted put/head/get/delete round-trip.

See `docs/API.md`, `docs/ARCHITECTURE.md`, `docs/SECURITY.md`, and `docs/ROADMAP.md`.

### Release rule

This branch is proposed as a draft PR for review; it is not a public launch. No merge to `main` or clinical deployment until explicit owner approval and security/legal sign-off.

## OpenDentist-inspired lab workflow and PowerSync service sandbox (review only)

A new **synthetic-only** laboratory tracking module (Arabic Flutter + tenant-scoped .NET API)
is available on the stacked review branch, with lab-case validation, workflow states,
and cross-clinic/idempotency smoke checks. The user-provided OpenDentist MIT source
was reviewed for functionality; its Cloudflare/D1 server was **not copied**.

An optional PowerSync Service sandbox is in `infra/powersync-lab/`, with an
isolated FAKE PostgreSQL database, MongoDB and loopback-only endpoint.
**The real Flutter app is not remotely synchronized**. See
`docs/OPENDENTIST_POWERSYNC_INTEGRATION.md` for licensing, exact APIs and
remaining medical privacy restrictions. No clinical use or deployment is approved.

## Real OSS integrations / إضافات برمجية فعلية

**Added on stacked draft PR #13 (feature branch only, not main):**

- Flutter dental FDI chart with clinic-scoped PostgreSQL findings and treatment plans:
  `apps/clinic_app/lib/odontogram_page.dart` and `backend/Dental.Api/ClinicalModules.cs`.
- Runnable Arabic React Advanced Odontogram using the real MIT npm library:
  `apps/odontogram_web/src/main.tsx` (start using `npm install && npm run dev`).
- Drift + drift_flutter SQLite offline sandbox, including a persistence/reopen test:
  `apps/clinic_app/lib/offline_demo_db.dart` and its test. **Generated FAKE records only**, not encrypted medical records.
- Firely .NET SDK FHIR R4 serialized patient preview for own-clinic development data:
  `backend/Dental.Api/FhirPreviewEndpoints.cs`, not inter-clinic sharing.
- See `docs/OSS_INTEGRATION.md` and `THIRD_PARTY_NOTICES.md` for exact implementation status and license conditions.

All of these components remain research/development modules, NOT a clinical deployment. The application does not yet meet the offline encrypted health-data or consent-based exchange requirements.


## Essential workflow additions (current stacked feature branch)
- Flutter appointment booking, new MRU invoices and partial payments: apps/clinic_app/lib/clinic_workflows.dart.
- API operation UUID retries for bookings/invoices/payments, with mismatched retries rejected to avoid accidental duplicates.
- Accountant-only patient picker returns patient names and IDs without clinical notes.
- Staff account deactivation takes effect on the next authenticated online request.
- PowerSync Dart SDK integrated in apps/clinic_app/lib/powersync_lab.dart as local-only generated FAKE records. The production sync server is NOT connected.
- See docs/ESSENTIAL_PRIORITIES.md for roadmap and release blockers.

## Platform control plane — review branch
A separate platform-admin role can list clinic metadata, inspect aggregate active-account counts, suspend/reactivate clinics with a reason, and review platform audit events. It cannot access patient, visit, diagnosis, radiograph or invoice records. The current Flutter prototype includes a separate platform-admin login mode and clinic-control screen. Provisioning is Development-only; the schema SQL is a draft and production migrations/security review remain required. See `docs/KULVAR_PLATFORM_ADMIN_ADAPTATION.md`.


## Medical file storage — development prototype only

The stacked review branch adds backend-only SeaweedFS S3 storage for synthetic files. `POST /api/v1/patients/{patientId}/medical-files` accepts a raw PNG/JPEG/PDF/DICOM body with `X-Operation-Id` and `X-File-Name`; `GET` lists metadata and downloads by file ID. The API stores opaque S3 keys server-side, requests SSE-S3 AES256, protects metadata with the `MedicalFiles` PostgreSQL RLS policy, and requires a fail-closed ClamAV scan before persistence. Apply migrations in order: `20261121_postgres_rls_tenant_isolation.sql`, `20261122_powersync_device_security.sql`, then `20261122_medical_files_rls.sql`. Maximum upload: 64 MiB. The synthetic API test includes the harmless EICAR signature; runtime CI has not executed because GitHub Actions runners are not being allocated. **Do not use real patient files** until runtime tests pass and production KMS/key rotation, HTTPS, object+database backups, retention/deletion, orphan recovery and independent security/privacy review are complete. See `docs/SEAWEEDFS_MEDICAL_STORAGE.md`.
