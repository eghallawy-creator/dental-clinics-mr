#!/usr/bin/env python3
"""Static release guard for the clinic-scoped PowerSync schema migration."""
from pathlib import Path

SQL_PATH = Path("infra/migrations/20261122_powersync_clinical_sync.sql")
sql = SQL_PATH.read_text(encoding="utf-8")

required = {
    "RLS predecessor preflight": "Apply 20261122_powersync_device_security.sql",
    "FORCE RLS preflight": "relforcerowsecurity",
    "tenant policy preflight": "clinic_isolation_floor",
    "restricted migration role": "dental_auth_definer",
    "one-transaction definer backfill": "SECURITY DEFINER",
    "temporary definer execution": "SET LOCAL ROLE dental_auth_definer",
    "temporary function cleanup": "DROP FUNCTION public.dental_backfill_powersync_operation_ids_20261122()",
    "temporary schema privilege cleanup": "REVOKE CREATE ON SCHEMA public FROM dental_auth_definer",
    "temporary column privilege cleanup": "FROM dental_auth_definer",
    "deterministic receipt backfill": 'SET "OperationId" = "Id"',
    "receipt idempotency index": "UX_SyncOperationReceipts_Clinic_Operation",
    "visit idempotency index": "UX_Visits_Clinic_Operation",
    "same-clinic patient FK": "FK_Visits_Patients_ClinicId_PatientId",
    "same-clinic dentist FK": "FK_Visits_Staff_ClinicId_DentistId",
    "validated constraints": "VALIDATE CONSTRAINT",
}

missing = [label for label, token in required.items() if token not in sql]
if missing:
    raise SystemExit("FAIL: missing PowerSync migration safeguards: " + ", ".join(missing))

for table in ("TrustedDevices", "SyncOperationReceipts"):
    unsafe_create = f'CREATE TABLE IF NOT EXISTS public."{table}"'
    if unsafe_create in sql:
        raise SystemExit(
            f"FAIL: {table} must come from the predecessor RLS migration; "
            "this migration must fail closed rather than create an unprotected table"
        )

if "gen_random_uuid()" in sql:
    raise SystemExit(
        "FAIL: legacy operation IDs must be deterministic across migration retries"
    )

if 'ALTER COLUMN "OperationId" SET NOT NULL' not in sql:
    raise SystemExit("FAIL: operation IDs must be NOT NULL after the backfill")

print("PASS: PowerSync migration is RLS-preflighted, deterministic, tenant-linked and cleans temporary privileges")
