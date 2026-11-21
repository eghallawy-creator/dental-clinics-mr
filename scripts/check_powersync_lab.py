#!/usr/bin/env python3
"""Reject obvious accidental clinical-data replication in the optional demo stack.
This static check is NOT a substitute for an actual security audit."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
lab = root / "infra" / "powersync-lab"
rules = (lab / "powersync.yaml").read_text(encoding="utf-8")
compose = (lab / "compose.yaml").read_text(encoding="utf-8")
sql = (lab / "init.sql").read_text(encoding="utf-8")
flutter = (root / "apps/clinic_app/lib/powersync_lab.dart").read_text(encoding="utf-8")

queries = re.findall(r"(?m)^\s*-\s*(SELECT\s+[^\n]+)", rules, flags=re.I)
assert queries, "missing explicit PowerSync source queries"
for query in queries:
    assert re.search(r"\bFROM\s+fake_events\b", query, flags=re.I), query
    assert not re.search(r"\bJOIN\b", query, flags=re.I), query
    for forbidden in ("patient", "clinic", "invoice", "visit", "appointment",
                      "treatment", "medical", "lab_case", "staff", "payment"):
        assert forbidden not in query.lower(), "protected content in query: " + forbidden
assert "powersync_fake" in compose and "dental_demo" not in compose
assert "127.0.0.1:8088:80" in compose, "PowerSync container port must match the official image"
assert "journeyapps/powersync-service:1.29.1" in compose, "pin the reviewed service release"
assert "journeyapps/powersync-service:latest" not in compose, "do not use a mutable image tag"
assert "internal: true" in compose
assert "PS_LAB_JWT_SECRET" in rules and "DENTAL_JWT_SECRET" not in rules
assert "CREATE TABLE IF NOT EXISTS public.fake_events" in sql
assert "Table.localOnly('fake_events'" in flutter, "clinical sync connection must remain disabled"
assert "profiles: [powersync-lab]" in compose
print("PASS: PowerSync service lab is opt-in and limited to FAKE events")
