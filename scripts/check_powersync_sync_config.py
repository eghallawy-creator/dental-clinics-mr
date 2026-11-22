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

matches = list(re.finditer(r"(?m)^  ([a-z][a-z0-9_]*):\s*$", text))
streams = {}
for index, match in enumerate(matches):
    name = match.group(1)
    start = match.end()
    end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
    streams[name] = text[start:end]

if len(streams) != 12:
    raise SystemExit(f"FAIL: expected 12 streams, found {len(streams)}")

for name, block in streams.items():
    if "auto_subscribe: true" not in block or "query: |" not in block:
        raise SystemExit(f"FAIL: {name} must be an auto-subscribed SQL stream")
    if not re.search(
        r"""WHERE\s+"ClinicId"\s*=\s*auth\.parameter\(\s*'clinic_id'\s*\)""",
        block,
        re.IGNORECASE | re.DOTALL,
    ):
        raise SystemExit(f"FAIL: {name} is missing its signed clinic filter")
    if "auth.parameter('role')" not in block:
        raise SystemExit(f"FAIL: {name} is missing its signed role filter")
    if not re.search(r'FROM\s+"[A-Za-z][A-Za-z0-9_]*"', block):
        raise SystemExit(f"FAIL: {name} has no explicit quoted source table")
    query = block.split("query: |", 1)[1]
    select_part = query.split("FROM", 1)[0]
    if re.search(r"\bSELECT\s+\*", select_part, re.IGNORECASE):
        raise SystemExit(f"FAIL: {name} must use an explicit column projection")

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

print(f"PASS: {len(streams)} streams have clinic/role filters and explicit safe projections")
