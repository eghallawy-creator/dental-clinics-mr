# OSS clinical integration — working code

## Actual functions added in this branch

1. The authenticated API has ToothFindings and TreatmentPlanItems tables in PostgreSQL, tenant isolation, append-only dental observations, FDI validation, controlled treatment status transitions and operation IDs for retry deduplication.
2. The Arabic Flutter application displays and edits a patient's permanent-tooth FDI chart and treatment plan through those new API endpoints (connected mode only).
3. The self-contained apps/odontogram_web imports the actual React Advanced Odontogram npm runtime at version 2.8.0 (MIT) and renders its editor, not just a link or name. This chart is demo-only and deliberately disconnected from real clinical records.
4. Synthetic API integration tests cover tenant isolation, FDI validation, idempotency, treatment state versions and cross-clinic access denial.

## Compatibility decision

- React Advanced Odontogram is React, not a Flutter widget; shipped in a separate web sub-application for now, not silently inserted into a native Flutter screen.
- GPL-3.0 sources (Apexo, OpenEMR, ERPNext) were not copied into the application; their workflows informed original API requirements. GPL compatibility for a future commercial distribution requires an explicit legal decision.
- PowerSync, Drift and FHIR are future dedicated work; listing them is not equivalent to installing them. We will only mark them complete when running code and tests exist.

## Important limitations

No encrypted offline EHR, access across 200 live clinics, consent-based sharing, production migrations, production key management, clinical review, or deployment exists yet. Do not enter real patient data. For a fresh development PostgreSQL schema the new tables are automatically created only when DENTAL_DEMO_SCHEMA=true; **EnsureCreated does not migrate existing databases**. A real EF migration and a safe data migration strategy are required before using persistent clinic data. This branch is for synthetic CI data only.
