# Critical clinical safety alerts — implemented in this change

The API and Flutter UI now contain an actual clinical alert record linked to an existing patient in one clinic. Medical alert categories: allergy, chronic condition, medication, dental risk. Severity: unknown/mild/moderate/severe. Status: active/resolved.

## Real code
- backend/Dental.Api/Models.cs: entity MedicalAlert, indexes, tenant ID, optimistic concurrency.
- backend/Dental.Api/MedicalAlertEndpoints.cs: GET/POST/PUT endpoints, strict clinic scoped access, read audit, status update, idempotent request ID.
- apps/clinic_app/lib/medical_alerts_page.dart: Arabic doctor/assistant view, add/edit status through real API.
- apps/clinic_app/lib/main.dart: patient detail navigation.
- scripts/smoke_api.py: HTTP integration tests for two isolated synthetic clinics, unauthorized financial role, stale update.
- backend/Dental.Api.Tests/MedicalAlertValidationTests.cs: validation unit tests.

## Important security limitation

- Test-only. The UI is connected-only and has no offline clinical storage. Not safe to use for actual patient allergies or treatment decisions.
- Current CI uses Development-only EF EnsureCreated for fresh databases. It does not apply schema changes to existing installations; production EF migrations must be reviewed first.
- Clinic identity derived from signed JWT, each operation checks patient belongs to same clinic.
- Every read creates basic audit but comprehensive governance, logging, retention and consent workflows are not implemented.
- No inter-clinic patient file sharing is enabled. Clinicians must still verify allergies independently.
- Encrypted local storage and secure sync are separate, high priority work items.

## Next technical priorities
1. Production schema migrations and database-level row isolation plus automated negative tests.
2. Encrypted SQLite using reviewed SQLCipher and platform protected key handling. Avoid sensitive diagnostics.
3. PowerSync only after tenant-scoped sync rules, permission revalidation, device revocation and retention tests.
4. Full accounting and clinical encounter safety tests, independent review before production.
