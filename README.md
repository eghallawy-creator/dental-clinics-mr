# Dental Clinics MR — منصة إدارة عيادات الأسنان

**Engineering prototype. Synthetic data only. No clinical or public release approval.**

.NET 10 / PostgreSQL 17 API, Flutter clinic application, and React FDI odontogram for a proposed dental-clinic platform in Mauritania. Arabic and French are supported in the login/navigation shell; module-wide translation remains incomplete. Currency is MRU and tooth numbering is FDI.

## Integrated review scope

This integration combines the existing reviewed-feature branches with repairs and executable verification. It does not merge or deploy `main`.

- Signed tenant context, Finbuckle filters, PostgreSQL FORCE RLS, composite clinic foreign keys, restricted runtime role and startup drift checks.
- Separate platform control plane for clinic metadata, staff counts, plans and subscriptions; no platform access to medical records.
- EF Core schema/security migrations and an explicit migration-only command using separate credentials.
- Trusted-device registration/revocation, versioned encrypted device secrets, server-signed RS256 offline authorization and short-lived PowerSync credentials.
- Transactional patient-directory upload lane with operation receipts and version conflicts. Other clinical uploads and a verified running replication service remain unfinished.
- Online clinical/booking/staff workflows, queue/waitlist, treatment invoicing, receipts, append-only refunds and a clinic-scoped cash-movement report. This is not complete accounting or inventory management.
- Optional private S3/SeaweedFS medical-file API with mandatory fail-closed ClamAV scanning. Resumable tus uploads remain unimplemented.
- pgBackRest/Restic backup tooling and a reproducible encrypted, consistent database-plus-file restore drill using generated fixtures.
- Mobile QA/Fastlane templates and physical-device scripts. Actual devices, signing and store releases require external execution and accounts.

See [completion and verification status](docs/COMPLETION_STATUS_AR_FR.md) for the evidence and unresolved work for all requested tasks.

## Repository

- `backend/Dental.Api`: API, authorization, business endpoints and migrations.
- `backend/Dental.Api.Tests`: unit and PostgreSQL integration tests.
- `apps/clinic_app`: Flutter online UI; encrypted local storage/sync components are experimental and are not an approved offline medical application.
- `apps/odontogram_web`: MIT React Advanced Odontogram demo.
- `infra`: disposable PostgreSQL, role provisioning, RLS, optional storage/sync labs and backups.
- `scripts`: synthetic API/isolation/business/sync and backup verification.

## Synthetic local setup

1. Install .NET SDK 10, PostgreSQL client tools and Docker (or a local PostgreSQL 17 test instance).
2. Copy `.env.example` to `.env`, replace placeholders with unique random values, and export the variables for the shell that runs .NET. Compose does not export variables into your shell.
3. Start the disposable database: `docker compose --env-file .env -f infra/compose.yaml up -d`.
4. Follow [migration/role provisioning order](infra/migrations/README.md): create the EF schema baseline, provision the separate database-held HMAC key, then apply security migrations. Runtime startup fails when RLS is absent or unsafe.
5. Bootstrap only generated demo clinics in Development using `--bootstrap-demo`, and optionally `--bootstrap-platform-admin`. Production identity provisioning and MFA are not complete.
6. Run `dotnet run --project backend/Dental.Api`. The API runtime uses only `ConnectionStrings__Default` (`dental_app`); privileged migration/root credentials must not be in a deployed API.
7. `/health` is liveness; `/health/ready` checks runtime PostgreSQL connectivity and returns 503 on dependency failure without connection details.

Migration-only example: `dotnet run --project backend/Dental.Api -- --migrate-db`. The command requires `ConnectionStrings__Migrator`, runs before API/JWT setup, and exits without starting a server. Read the migration runbook before using a target or rollback flag. Never apply an empty-database baseline blindly to an existing `EnsureCreated` database.

Clinic login: `POST /api/v1/auth/login`. Platform login: `POST /api/v1/platform/auth/login`. See [API documentation](docs/API.md). HTTPS and distinct keys are required for device/storage/sync features; missing optional service configuration fails closed.

## Verification

- `dotnet test backend/Dental.Api.Tests -c Release --filter 'Category!=Docker'`.
- `dotnet test backend/Dental.Api.Tests -c Release --filter 'Category=Docker'` requires Docker.
- PostgreSQL API/RLS/migration suites: [.github/workflows/api-smoke.yml](.github/workflows/api-smoke.yml) and [CI verification](docs/CI_VERIFICATION.md).
- Flutter: `flutter pub get`, `flutter analyze --fatal-infos`, `flutter test` in `apps/clinic_app`.
- [Mobile release requirements](docs/MOBILE_RELEASE_READINESS.md) and [backup tooling](infra/backup/README.md).

GitHub Actions currently has an account billing/spending runner blocker. Checked-in jobs and passing local tests cannot remove that account-level block; a successful hosted run must still be observed after it is resolved.

## Release requirements

No real patient records, public deployment or merge to `main` until the relevant security, clinical, privacy and owner approvals have actual evidence. Independent penetration testing, physical Android/iOS tests, verified production recovery and operating procedures remain necessary. Cross-clinic medical sharing stays disabled.

- [Mauritania privacy review packet](docs/MAURITANIA_PRIVACY_REVIEW.md): official APD references and unresolved legal/hosting decisions; not legal approval.
- [Arabic/French pilot acceptance protocol](docs/PILOT_ACCEPTANCE_AR_FR.md): ready to execute with dentists; not signed acceptance.
- [Third-party licenses and notices](THIRD_PARTY_NOTICES.md).

## Native Windows local clinic stack (synthetic only)

The repository now includes a loopback-only local Docker Compose stack and native Flutter Windows setup scripts. See [Arabic Windows setup guide](docs/WINDOWS_LOCAL_SETUP_AR.md).

- Run `INIT-LOCAL-ENV.cmd` once to generate private local demo credentials in ignored `.env`.
- Run `START-LOCAL-CLINIC.cmd` to apply the EF baseline, provision the protected RLS HMAC key, apply the isolation migration, bootstrap one synthetic clinic, wait for API readiness, and start the native Windows client.
- Run `CHECK-LOCAL-CLINIC.cmd` for diagnostics and `STOP-LOCAL-CLINIC.cmd` to stop services without deleting the PostgreSQL volume.
- Run `BUILD-WINDOWS-DEMO.cmd` with Flutter, Visual Studio C++ desktop workload, and Inno Setup 6 to create an unsigned native Windows installer and portable QA ZIP.

The API and PostgreSQL ports bind to 127.0.0.1 only. This is a Development-only synthetic environment. The Setup EXE installs the desktop client only; it does not bundle the database or server. Medical object storage is disabled in the local Compose stack. Do not enter real patient data.
