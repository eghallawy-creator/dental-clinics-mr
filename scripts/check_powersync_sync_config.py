#!/usr/bin/env python3
"""Static safety guard for the opt-in PowerSync Sync Streams example.

This is not a substitute for compiling the config with PowerSync Service or
running tenant-isolation tests against PostgreSQL.
"""
from pathlib import Path
import re
import sys

CONFIG = Path(__file__).resolve().parents[1] / "infra/powersync-clinical/sync-config.yaml.example"
text = CONFIG.read_text(encoding="utf-8")

if not re.search(r"(?m)^config:\s*\n\s+edition:\s*3\s*$", text):
    raise SystemExit("FAIL: Sync Streams edition 3 is required")

if "::" in text:
    raise SystemExit("FAIL: use supported CAST(expr AS TEXT) syntax, not PostgreSQL :: casts")

matches = list(re.finditer(r"(?m)^  ([a-z][a-z0-9_]*):\s*$", text))
streams = {}
for index, match in enumerate(matches):
    name = match.group(1)
    start = match.end()
    end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
    streams[name] = text[start:end]

if len(streams) != 12:
    raise SystemExit(f"FAIL: expected 12 streams, found {len(streams)}")

SCHEMA = Path(__file__).resolve().parents[1] / "apps/clinic_app/lib/clinical_offline_database.dart"
schema_text = SCHEMA.read_text(encoding="utf-8")
table_matches = list(re.finditer(
    r"ps\.Table(?:\.localOnly)?\(\s*'([a-z][a-z0-9_]*)'",
    schema_text,
))
local_tables = {}
local_only_tables = set()
for index, match in enumerate(table_matches):
    table_name = match.group(1)
    end = table_matches[index + 1].start() if index + 1 < len(table_matches) else len(schema_text)
    table_block = schema_text[match.start():end]
    columns = {"id"} | set(re.findall(
        r"ps\.Column\.(?:text|integer)\('([a-z][a-z0-9_]*)'\)",
        table_block,
    ))
    local_tables[table_name] = columns
    if ".localOnly" in match.group(0):
        local_only_tables.add(table_name)

for required_local_table in ("sync_conflicts", "sync_metadata"):
    if required_local_table not in local_only_tables:
        raise SystemExit(f"FAIL: {required_local_table} must remain a local-only table")

stream_table_names = set()

for name, block in streams.items():
    if "auto_subscribe: true" not in block or "query: |" not in block:
        raise SystemExit(f"FAIL: {name} must be an auto-subscribed SQL stream")
    if not re.search(
        r"""WHERE\s+CAST\(\s*"ClinicId"\s+AS\s+TEXT\s*\)\s*=\s*auth\.parameter\(\s*'clinic_id'\s*\)""",
        block,
        re.IGNORECASE | re.DOTALL,
    ):
        raise SystemExit(f"FAIL: {name} is missing its signed clinic filter")
    if "auth.parameter('role')" not in block:
        raise SystemExit(f"FAIL: {name} is missing its signed role filter")
    if "auth.parameter('scope') = 'clinic_sync:read'" not in block:
        raise SystemExit(f"FAIL: {name} is missing its signed read-only scope filter")
    if "auth.parameter('device_id') IS NOT NULL" not in block:
        raise SystemExit(f"FAIL: {name} is missing its signed device binding filter")
    source_alias = re.search(
        r'FROM\s+"([A-Za-z][A-Za-z0-9_]*)"\s+AS\s+([a-z][a-z0-9_]*)',
        block,
        re.IGNORECASE,
    )
    if source_alias is None:
        raise SystemExit(f"FAIL: {name} must explicitly alias its source table")
    expected_aliases = {
        "Patients": "patients",
        "Visits": "visits",
        "Appointments": "appointments",
        "DentalChairs": "dental_chairs",
        "Staff": "staff",
        "Invoices": "invoices",
        "Payments": "payments",
        "MedicalAlerts": "medical_alerts",
        "ToothFindings": "tooth_findings",
        "TreatmentPlanItems": "treatment_plan_items",
        "LabCases": "lab_cases",
    }
    if expected_aliases.get(source_alias.group(1)) != source_alias.group(2):
        raise SystemExit(f"FAIL: {name} has an unexpected PowerSync table alias")
    table_name = source_alias.group(2)
    stream_table_names.add(table_name)
    query = block.split("query: |", 1)[1]
    select_part = query.split("FROM", 1)[0]
    selected_columns = {"id"} | set(re.findall(
        r"\bAS\s+([a-z][a-z0-9_]*)",
        select_part,
        re.IGNORECASE,
    ))
    if table_name not in local_tables:
        raise SystemExit(f"FAIL: {name} targets a table missing from the Flutter schema")
    missing_columns = selected_columns - local_tables[table_name]
    if missing_columns:
        raise SystemExit(
            f"FAIL: {name} selects columns missing from {table_name}: "
            + ", ".join(sorted(missing_columns))
        )
    if re.search(r"\bSELECT\s+\*", select_part, re.IGNORECASE):
        raise SystemExit(f"FAIL: {name} must use an explicit column projection")

sync_local_tables = set(local_tables) - local_only_tables
if stream_table_names != sync_local_tables:
    missing = sorted(sync_local_tables - stream_table_names)
    unexpected = sorted(stream_table_names - sync_local_tables)
    raise SystemExit(
        "FAIL: PowerSync stream tables do not match the Flutter schema; "
        f"missing={missing}, unexpected={unexpected}"
    )

for forbidden in (
    "PasswordHash",
    "EmailNormalized",
    "PngBytes",
    "SyntheticPatientImages",
    "PlatformAdmins",
    "PlatformAuditEvents",
    "AuditEvents",
):
    if forbidden.lower() in text.lower():
        raise SystemExit(f"FAIL: forbidden field/table appears in sync config: {forbidden}")

billing = streams.get("clinic_billing_patient_options", "")
if not re.search(r"auth\.parameter\('role'\)\s*=\s*'accountant'", billing):
    raise SystemExit("FAIL: minimal billing patient directory must be accountant-only")

dentists = streams.get("clinic_dentist_resources", "")
if '"Role" = \'dentist\'' not in dentists or '"Active" AS active' not in dentists:
    raise SystemExit("FAIL: dentist resource projection must be role- and active-aware")

chairs = streams.get("clinic_dental_chairs", "")
if '"Active" AS active' not in chairs:
    raise SystemExit("FAIL: chair projection must include active status")

# These rows are created/updated with client-generated operation IDs. Visits
# do not yet have an OperationId property in the current EF Core model.
for name in (
    "clinic_patients",
    "clinic_appointments",
    "clinic_invoices",
    "clinic_payments",
    "clinic_medical_alerts",
    "clinic_tooth_findings",
    "clinic_treatment_plan",
    "clinic_lab_cases",
):
    if '"OperationId" AS operation_id' not in streams[name]:
        raise SystemExit(f"FAIL: {name} must project its idempotency key")

if '"OperationId" AS operation_id' in streams["clinic_visits"]:
    raise SystemExit("FAIL: Visits does not currently have an OperationId column")

for name, column in (
    ("clinic_invoices", "TotalMru"),
    ("clinic_payments", "AmountMru"),
    ("clinic_treatment_plan", "FeeMru"),
    ("clinic_lab_cases", "FeeMru"),
):
    if f'CAST("{column}" AS TEXT)' not in streams[name]:
        raise SystemExit(f"FAIL: {name} must preserve exact decimal values as text")

print(f"PASS: {len(streams)} streams have tenant/role filters, explicit safe projections and idempotency fields")
