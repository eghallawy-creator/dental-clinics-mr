# Review of all-projects(1).zip — 2026-11-22

Status: **source audit and integration decisions only**. No upstream source tree was copied into the product, no dependency was added by this review, and nothing was merged to `main`.

## Scope

The archive contains 22 upstream project trees. It is a consolidation of several previously reviewed archives plus additional candidates. The review focused on relevance to the current .NET 10 / PostgreSQL 17 / Flutter application, actual README claims, package/runtime constraints, and license files present in the archive.

## New or newly useful candidates

| Project | Archive evidence | Relevance | Decision |
|---|---|---|---|
| Testcontainers for .NET | MIT; source snapshot reports version 4.18.0; SDK 10.0.400 | Reproducible disposable PostgreSQL integration tests, including RLS and migration tests | **High priority for test infrastructure.** Add the PostgreSQL module to the test project only after the current RLS build is green. Keep real PostgreSQL tests; do not replace them with EF InMemory. |
| OpenTelemetry .NET | Apache-2.0; repository snapshot pins SDK 11.0.100 while containing .NET 10 package-version overrides | API traces, metrics, dependency latency and operational diagnostics | **Recommended after RLS stabilizes.** Use package versions compatible with net10.0. Do not emit patient names, identifiers, clinical text, tokens, request bodies or other PHI as telemetry attributes. |
| SeaweedFS | Apache-2.0; Go module declares Go 1.26.6; S3-compatible object storage and distributed file storage | Future encrypted medical attachments and imaging object storage | **Architecture candidate only.** No deployment or credentials exist. First define tenant-scoped object keys, encryption, TLS, key rotation, retention, malware/content validation, immutable audit, backup and restore. |
| Orthanc | Source identifies Orthanc 1.13.1 (2026-11-17); GPL-3.0 in `COPYING` | DICOM server for radiology images | **Do not vendor or bundle yet.** GPL-3.0 distribution obligations need legal review for the intended commercial product. A separate service still needs an approved DICOMweb, authorization, de-identification, storage, audit, retention and backup design. |
| Merconiq | MIT; .NET SDK pinned to 10.0.300 | Inventory, suppliers, locations, purchase orders, stock movements and stock reports | **Use as a domain/workflow reference, not as a drop-in ERP.** Its README describes accounting as roadmap scope, not a currently available accounting module. The archive also contains `build_errors.txt` showing a Razor EventCallback build failure in Purchase Orders. Audit its tenant model, posting invariants and tests before adapting any domain code. |
| Dart PDF / Printing | Apache-2.0; `pdf` 3.13.1 requires Dart >=3.12; `printing` 5.15.1 requires Dart >=3.12 and Flutter >=3.41 | Flutter-generated invoices, prescriptions and reports; platform printing | **Good later candidate.** Confirm the actual Flutter/Dart version used by CI before adding. Validate Arabic shaping/RTL, embedded fonts, A4 and receipt sizes, and printer output. |
| PowerSync Dart SDK | Archive package version 2.6.2; package requires Dart >=3.10 | Offline-first Flutter sync | **Already present** in `apps/clinic_app/pubspec.yaml` as `powersync: ^2.6.2`; do not vendor the SDK source. The app currently declares Dart >=3.8 while this dependency requires >=3.10, so align the app's declared lower bound with the dependency when making the next Flutter metadata update. |
| Kulvar / multi-tenant SaaS platform | README describes .NET 10, PostgreSQL RLS, separate app/platform/worker roles, outbox/inbox and Testcontainers; no root LICENSE file was found in this archive | Useful design patterns for separate database roles, durable workers, quota enforcement and RLS verification | **Design reference only.** Do not copy or redistribute source without a confirmed license. Its own verification document records a historical test run; that is not evidence that our product has passed those tests. |
| multitenant-aspnet-api | MIT; README targets ASP.NET Core 11 and its `global.json` pins SDK 11.0.100 | Refresh-token rotation, authorization, rate limiting and real PostgreSQL tests | **Reference only.** It is not a drop-in for our .NET 10 API; port only individually reviewed patterns with net10-compatible APIs and tests. |
| saas-rls-starter | MIT; .NET 10 / PostgreSQL 17 | RLS policies, transaction-local tenant context, connection-pool and PgBouncer safety, restricted database roles | **High-value security reference.** Compare its test cases with the open RLS branch; do not replace our current HMAC design without a threat-model review. |

## Existing components confirmed in the bundle

These are not new integrations and remain governed by the earlier review in `docs/UPLOADED_COMPONENTS_REVIEW_20261121.md` and `docs/EXTERNAL_COMPONENTS.md`:

- Finbuckle.MultiTenant 10.2.0 is already referenced by the backend.
- `flutter_secure_storage` 11.2.0 is already referenced by Flutter; its current implementation is limited to the documented session/demo-key scope.
- PowerSync Service 1.29.1 remains an isolated synthetic-data lab, not a production clinical sync deployment.
- Restic remains a synthetic-only backup/restore drill.
- pgBackRest remains a runbook/configuration candidate, not an active production database backup.
- Refine, OHIF Viewers, tusdotnet, Kill Bill, OpenIddict, ERPNext and Fastlane remain deferred under their previously recorded boundaries. In particular, do not copy GPL-licensed ERPNext source into this product.

## Recommended integration order

1. **Repair and prove the current RLS branch first.** The previous PR #29 CI attempt failed because `StaffEndpoints.cs` lacked `using System.Data;` for `IsolationLevel`. The latest observed PR head now contains that import and its Backend CI has passed; the PostgreSQL RLS smoke and Flutter runs were still in progress at the time of this update. Treat the branch as unverified until all required checks finish successfully; nullable converter warnings in `Models.cs` remain to be reviewed.
2. Add Testcontainers-based PostgreSQL tests for RLS policies, restricted roles, composite foreign keys, connection-pool reuse, migrations and negative cross-tenant access. Keep CI fail-closed.
3. Implement separate least-privilege database connections for clinic API, platform administration and background workers. The current platform prototype documents shared database-role access as a production gap.
4. Add OpenTelemetry with strict PHI redaction and bounded-cardinality attributes.
5. Define the encrypted object-storage boundary; then evaluate SeaweedFS and the DICOM/Orthanc deployment separately.
6. Adapt Merconiq inventory/procurement workflows only after mapping them to clinic tenancy, stock ownership, audit, idempotency and double-entry accounting requirements.
7. Add PDF generation/printing after the Flutter SDK baseline and Arabic typography/printer tests are pinned.

## Explicit non-actions

- No source archive was copied wholesale into the repository.
- No GPL-3.0 source (Orthanc or ERPNext) was incorporated.
- No patient data, production credentials, storage buckets, payment providers or public services were enabled.
- No pull request was merged and `main` was not modified by this review.

## Upstream references

- https://github.com/testcontainers/testcontainers-dotnet
- https://github.com/open-telemetry/opentelemetry-dotnet
- https://github.com/seaweedfs/seaweedfs
- https://www.orthanc-server.com/
- https://github.com/nirzaf/merconiq
- https://github.com/DavBfr/dart_pdf
- https://github.com/powersync-ja/powersync.dart
- https://github.com/MFarooqTahir/multitenant-aspnet-api
- https://github.com/hekimcan206/saas-rls-starter
