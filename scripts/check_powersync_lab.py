#!/usr/bin/env python3
"""Static FAKE-only safety checks; NOT a clinical security audit or sync test."""
from pathlib import Path
import re


EXPECTED_QUERY = (
    "SELECT id, fake_label, created_at FROM fake_events "
    "WHERE owner_id = auth.user_id()"
)


def validate_query(query: str) -> None:
    """Fail closed if a future edit broadens the single synthetic stream."""
    assert " ".join(query.strip().split()) == EXPECTED_QUERY, (
        "Unapproved or unscoped PowerSync query: " + query
    )


def check() -> None:
    root = Path(__file__).resolve().parents[1]
    lab = root / "infra" / "powersync-lab"
    rules = (lab / "powersync.yaml").read_text(encoding="utf-8")
    compose = (lab / "compose.yaml").read_text(encoding="utf-8")
    sql = (lab / "init.sql").read_text(encoding="utf-8")
    flutter = (root / "apps/clinic_app/lib/powersync_lab.dart").read_text(encoding="utf-8")

    queries = re.findall(r"(?m)^\s*-\s*(SELECT\s+[^\n]+)", rules, flags=re.I)
    assert len(queries) == 1, "Expected exactly one explicit FAKE-only stream query"
    validate_query(queries[0])
    assert not re.search(r"(?m)^\s+query\s*:", rules), "No secondary sync queries allowed"
    assert "edition: 3" in rules and "auth.user_id()" in rules
    assert "port: 80" in rules and "disable_telemetry_sharing: true" in rules
    assert "supabase: true" in rules
    assert 'audience: ["authenticated"]' in rules
    assert "PS_LAB_JWT_SECRET" in rules and "DENTAL_JWT_SECRET" not in rules

    assert "powersync_fake" in compose and "dental_demo" not in compose
    assert "127.0.0.1:8088:80" in compose
    assert "/probes/liveness" in compose
    assert "journeyapps/powersync-service:1.29.1" in compose
    assert "journeyapps/powersync-service:latest" not in compose
    assert "internal: true" in compose
    assert "mongo-rs-init:" in compose and "--replSet" in compose
    assert "service_completed_successfully" in compose
    assert "profiles: [powersync-lab]" in compose

    assert "CREATE TABLE IF NOT EXISTS public.fake_events" in sql
    assert "owner_id TEXT NOT NULL" in sql
    assert "'fake-clinic-a'" in sql and "'fake-clinic-b'" in sql
    assert "Table.localOnly('fake_events'" in flutter, (
        "Existing Flutter fake-data lab must stay local-only"
    )
    print("PASS: synthetic PowerSync service config is isolated and JWT-sub scoped")


if __name__ == "__main__":
    check()
