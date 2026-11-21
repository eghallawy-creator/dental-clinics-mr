# Open source integrations that contain REAL executable code

This branch introduces actual imports, executed modules, stored data structures, API routes and tests. It is stacked on PR #8, rather than modifying main without approval.

## Implemented

### 1. React Advanced Odontogram (MIT)
- Code: apps/odontogram_web/src/main.tsx
- Actual installed dependency: react-advanced-odontogram 2.8.0
- Renders an Arabic FDI SVG odontogram and supports demo JSON export; npm build is exercised by the web CI workflow.
- Separate web demonstration, **not yet embedded inside the Flutter EHR**.

### 2. Flutter native dental records (original new code)
- Code: apps/clinic_app/lib/odontogram_page.dart; backend/Dental.Api/ClinicalModules.cs
- Displays FDI numbering, tooth findings and treatment plans; reads/writes through the existing signed-JWT ASP.NET Core backend.
- Server validation, clinic isolation, versioned plan state updates and operation IDs. Patient records are not shared across clinics.
- PostgreSQL entity configuration: backend/Dental.Api/Models.cs

### 3. Drift / drift_flutter (MIT)
- Code: apps/clinic_app/lib/offline_demo_db.dart and offline_demo_page.dart
- A **real native SQLite demo database** accessible from the Flutter login view. Stores only auto-generated FAKE labels. It is deliberately unencrypted and unconnected to clinical patient records. Flutter unit tests exercise insert/read.
- This is not the clinical offline sync engine.

### 4. Firely .NET SDK (BSD-3-Clause)
- Code: backend/Dental.Api/FhirPreviewEndpoints.cs
- Actual NuGet reference: Hl7.Fhir.R4 6.8.0
- Serializes an authenticated, same-clinic development patient preview as FHIR R4 and records an audit event.
- The endpoint is disabled outside Development. It provides NO inter-clinic exchange or patient consent workflow.

### 5. Tests
- scripts/smoke_api.py runs synthetic PostgreSQL checks for tooth findings, treatment plans, cross-clinic isolation, FDI validation, operation idempotency, stale-version conflicts and FHIR preview restrictions.
- backend/Dental.Api.Tests verifies new clinical validation rules; Dart/Flutter checks are in the existing test suite.
- .github/workflows/odontogram-web-ci.yml builds the real React library integration.

## Intentionally NOT copied
GPL sources such as Apexo, OpenEMR or ERPNext are not vendored into the product; studying their workflows does not give blanket permission to copy their source into a potentially closed-source commercial app. Remote PowerSync service, production FHIR exchange and OHIF require architectural decisions, deployment and tests. The PowerSync SDK itself is now integrated for synthetic local-only data.

## Hard release blockers
Do not enter real patient data. We still lack security review, encrypted local medical storage, safe offline sync, a consent-and-sharing model, production PostgreSQL migrations, backup restore verification, clinical review, signed device apps, and Mauritanian privacy/legal approvals.

The Development-only EnsureCreated path **does not update existing databases**. Use a fresh CI database for tests. Plan versioned migrations before persistent use.

## Core daily clinic workflows (subsequent branch)
- Real PowerSyncDatabase and Table.localOnly example: apps/clinic_app/lib/powersync_lab.dart. Tests and offline lab UI exercise local fake-data persistence; no remote service or medical encryption.
- Bookings, MRU invoices and part-payments: apps/clinic_app/lib/clinic_workflows.dart, exposed in the existing Flutter appointment/invoice tabs.
- Backend clinic isolation, operation UUID/payload checks, billing-only patient name/ID list: backend/Dental.Api/Program.cs.
- Owner-only staff deactivation and online token revocation: backend/Dental.Api/StaffEndpoints.cs, Program.cs.
- New smoke tests in scripts/smoke_api.py cover retries, isolation and account deactivation.
- Schema change: Appointment and Invoice have new OperationId fields and unique indexes. Existing databases require migrations; development EnsureCreated is NOT a migration.
