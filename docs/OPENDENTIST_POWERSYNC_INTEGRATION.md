# OpenDentist and PowerSync sources — focused integration review

## Source archives reviewed, 21 November 2026

| Uploaded source | License in archive | Compatible role |
| --- | --- | --- |
| `OpenDentist-source.zip` | MIT, Copyright (c) 2026 Clawnify | Functional patterns for laboratory workflows, agenda, treatment and billing |
| `powersync-service-code-files.zip` | Apache-2.0 | Separate self-hosted replication service, **not** a replacement for the clinic API |

This is a focused integration into our EXISTING Flutter + .NET 10 + PostgreSQL
platform. OpenDentist's React/Hono/Cloudflare D1 app is a single-practice
application; its routes and SQLite-like schema do not enforce our per-clinic
tenant boundary and role policies. Replacing the API would break existing
idempotency and isolation. Its US insurance and ADA defaults also do not match
MRU and Mauritanian practice requirements.

## New code and behavior (review branch only)

- `backend/Dental.Api/LabCases.cs`: original .NET endpoints for dental
  laboratory orders, created under a specific patient's clinic. List endpoint
  uses clinic filter; writing is restricted to owner/dentist; medical read
  allowed owner/dentist/assistant. All record IDs are GUIDs and all amounts MRU.
- `backend/Dental.Api/Models.cs`: new `LabCase` table mapping,
  clinic-operation unique index, patient/clinic/status indexes and optimistic
  version token. New tables require **real EF migrations** before persistent use.
- `apps/clinic_app/lib/lab_cases_page.dart`: Arabic UI for synthetic lab
  work, including tooth FDI, color shade, fee and controlled status transitions.
- `scripts/smoke_api.py` + `LabCaseRulesTests.cs`: fake-data checks for
  cross-clinic denial, validation, idempotency, concurrency versioning and
  workflow transition order.
- `infra/powersync-lab/`: opt-in self-host experiment using a separate
  synthetic PostgreSQL source and MongoDB, with a stream containing only
  `fake_events`. The shipped Flutter PowerSync table remains LOCAL-ONLY; no
  clinical remote sync was enabled. The 1,325-entry PowerSync monorepo was
  deliberately not vendored.

## API contract

| Method | Path | Policy | Purpose |
| --- | --- | --- | --- |
| GET | `/api/v1/lab-cases?status=sent` | medical | Clinic-only lab list; optional exact status |
| GET | `/api/v1/patients/{id}/lab-cases` | medical | Patient's clinic-only lab history |
| POST | `/api/v1/patients/{id}/lab-cases` | medical_write | Create one operation-ID protected order |
| PUT | `/api/v1/lab-cases/{id}/status` | medical_write | Versioned state transition |

Creation JSON: `{ "operationId": "uuid", "labName": "FAKE LAB",
"caseType": "FAKE CROWN", "toothFdi": 36, "shade": "A2",
"feeMru": 320, "dueAt": null, "note": "SYNTHETIC" }`.

States: `sent` -> `in_lab` -> `received` -> `seated`; from `sent`
or `in_lab`, a cancellation is allowed. `received`, `seated`,
and `cancelled` cannot be cancelled/rewound by an unreviewed workflow.
New orders are created in `sent` state.

## Validation and audit caveats

- Server-side clinic isolation and role policies apply regardless of UI.
- Idempotency compares immutable creation fields; status is independently versioned.
- The API records metadata-only audit events; never include lab notes in the audit.
- Order notes should be clinically reviewed and made visible only where needed.
- Existing databases **cannot** be upgraded with `EnsureCreated`. Review
  EF migrations, rollback, backup restoration and schema compatibility.
- The Flutter UI currently has no due-date editor or file attachments, no
  external lab account, no procurement, no batch print and no offline upload.
- A full delegated clinical review, permissions audit, security testing and
  real two-device concurrency testing are required before release.
- No reliance on OpenDentist's Hono/D1 endpoints or its seeded example data.
- Neither external system was deployed. No real patient data are permitted.

## Source provenance

OpenDentist: `OpenDentist/README.md`, `LICENSE`,
`src/server/schema.sql`, `src/server/index.ts` and
`src/client/components/lab/lab-page.tsx` in user-provided archive.
PowerSync: `powersync-service/README.md`, `LICENSE`,
`service/README.md`, `service/local-dev/powersync-template.yaml`
and `sync-config-template.yaml` in user-provided archive.
No source files from either upstream project were directly embedded here.
