# Clinical creation idempotency — synthetic prototype only

This document applies to the draft branch based on `feat/appointment-safety-20261121`. It is not a clinical production release.

## Safety invariant

A client may retry a timed-out clinical creation request with the **same operationId** only when the original creation payload is unchanged. The server scopes operation IDs to the signed-in clinic and looks up the existing record before inserting another record.

For these routes:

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

The comparison includes the original record's **creation fields**, not its mutable lifecycle status (e.g. an alert resolved after creation or a plan status changed). Whitespace is normalized using the same `Trim()` rules at creation and retry.

## Automated regression

`scripts/smoke_api.py` uses ephemeral PostgreSQL and synthetic patients to assert retries are accepted only for identical payloads, while changed severity/name, diagnosis/note, and procedure/fee receive HTTP 409. The pre-existing tests cover clinic isolation and the other endpoint behaviors.

## Remaining blockers (do not use real patient data)

- Concurrent requests with the **same** new clinical operation ID still rely on the database unique index; explicit unique-violation recovery/replay behavior is not yet implemented for these three endpoints.
- Production EF Core migrations, encrypted clinical offline synchronization, authorization validation by independent reviewers, backups/restore drills, clinician acceptance, and Mauritanian data-protection review remain outstanding.
- A successful CI run is an engineering regression signal only, not certification of patient safety.

Do not merge, deploy, or handle actual patient information without explicit owner approval and the outstanding safety gates.
