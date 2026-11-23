# Clinical creation idempotency — release-blocking correctness control

This document applies to the current `feat/mobile-release-completion-20261122` integration branch. The project remains a prototype and is not approved for real patient data.

## Safety invariant

A client may retry a timed-out clinical creation request with the **same operationId** only when the original creation payload is unchanged. The server scopes operation IDs to the signed-in clinic and looks up the existing record before inserting another record.

For these routes:

- `POST /api/v1/patients`
- `POST /api/v1/visits`
- `POST /api/v1/patients/{patientId}/medical-alerts`
- `POST /api/v1/patients/{patientId}/tooth-findings`
- `POST /api/v1/patients/{patientId}/treatment-plan`

the expected outcomes are:

| Scenario | Response |
| --- | --- |
| First valid submission | HTTP 201; one record created |
| Retry with same operation ID and same normalized creation payload | HTTP 200; `repeated=true` and original ID |
| Same operation ID but different patient, allergy/severity, finding/note, procedure or fee | HTTP 409 `operation_payload_mismatch` |
| Invalid request | HTTP 400 |
| Patient does not belong to authenticated clinic | HTTP 404 |

For visit creation, the server now persists `OperationId` on the visit and enforces a clinic-scoped unique index. A retry is accepted only when patient, dentist, FDI tooth and normalized clinical note match the original visit. A changed payload with the same key returns HTTP 409. The Flutter client already generates one UUID per visit dialog and reuses it after an ambiguous network failure.

For alerts and treatment plans, the comparison includes the original record's **creation fields**, not its mutable lifecycle status (e.g. an alert resolved after creation or a plan status changed). Whitespace is normalized using the same `Trim()` rules at creation and retry.

## Automated regression

`scripts/smoke_api.py` uses PostgreSQL and synthetic patients to assert that visit retries return the original record, changed visit notes receive HTTP 409, and cross-clinic writes remain blocked. `backend/Dental.Api.Tests/VisitIdempotencyTests.cs` covers exact-payload matching and rejects changes to patient, dentist, tooth or note. Existing smoke assertions cover alerts, tooth findings, treatment plans, invoices, payments and tenant isolation.

## Database upgrade

For an existing PostgreSQL database, apply `infra/migrations/20261123_visit_operation_idempotency.sql` **before** deploying the API build that requires `CreateVisit.OperationId`. The migration backfills unique UUIDs for existing visits and creates `IX_Visits_ClinicId_OperationId`. New databases created from the current EF model receive the property and index automatically. The repository still lacks a complete automated EF migration/deployment pipeline; production schema rollout must therefore be explicitly managed and verified.

## Remaining blockers (do not use real patient data)

- Concurrent same-key visit submissions are protected by SERIALIZABLE transaction handling and the unique database index; a racing request may receive a retryable HTTP 409 and must retry with the same UUID and unchanged payload. A dedicated concurrent duplicate-visit PostgreSQL integration test is still required.
- Production EF Core migrations, encrypted clinical offline synchronization, authorization validation by independent reviewers, backups/restore drills, clinician acceptance, and Mauritanian data-protection review remain outstanding.
- A successful CI run is an engineering regression signal only, not certification of patient safety.

Do not merge, deploy, or handle actual patient information without explicit owner approval and the outstanding safety gates.
