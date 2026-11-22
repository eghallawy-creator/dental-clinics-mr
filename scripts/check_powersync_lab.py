#!/usr/bin/env python3
"""Static safety checks for the isolated RS256/JWKS PowerSync runtime lab.

This is not a substitute for executing the pinned PowerSync Service against the
synthetic PostgreSQL database and the real Dental API.
"""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
LAB = ROOT / "infra" / "powersync-lab"
RULES = LAB / "powersync.yaml"
EXPECTED_QUERY = (
    "SELECT id, fake_name, fake_phone, created_at FROM fake_patients "
    "WHERE CAST(clinic_id AS TEXT) = auth.parameter('clinic_id') "
    "AND auth.parameter('scope') = 'clinic_sync:read' "
    "AND auth.parameter('device_id') IS NOT NULL "
    "AND auth.parameter('role') IN ('owner', 'dentist', 'assistant', 'reception')"
)


def validate_query(query: str) -> None:
    assert " ".join(query.strip().split()) == EXPECTED_QUERY, (
        "Unapproved or unscoped PowerSync query: " + query
    )


def check() -> None:
    rules = RULES.read_text(encoding="utf-8")
    compose = (LAB / "compose.yaml").read_text(encoding="utf-8")
    sql = (LAB / "init.sql").read_text(encoding="utf-8")
    env = (LAB / ".env.example").read_text(encoding="utf-8")
    token_service = (ROOT / "backend/Dental.Api/PowerSyncTokenService.cs").read_text(encoding="utf-8")
    token_endpoint = (ROOT / "backend/Dental.Api/PowerSyncTokenEndpoints.cs").read_text(encoding="utf-8")
    devices = (ROOT / "backend/Dental.Api/DeviceEndpoints.cs").read_text(encoding="utf-8")
    connector = (ROOT / "apps/clinic_app/lib/dental_powersync_connector.dart").read_text(encoding="utf-8")
    setup = (ROOT / "scripts/prepare_powersync_e2e.py").read_text(encoding="utf-8")

    e2e = (ROOT / "apps/clinic_app/test/powersync_clinical_runtime_e2e_test.dart").read_text(encoding="utf-8")

    queries = re.findall(r"(?m)^\s*-\s*(SELECT\s+[^\n]+)", rules, flags=re.I)
    assert len(queries) == 1, "Expected exactly one explicit synthetic patient stream"
    validate_query(queries[0])
    assert "edition: 3" in rules
    assert "::" not in rules, "Use Sync Streams-supported CAST syntax"
    assert "jwks_uri: http://jwks-synthetic/jwks.json" in rules
    assert 'audience: ["dental-powersync"]' in rules
    assert "supabase:" not in rules and "PS_LAB_JWT_SECRET" not in rules

    for claim in (
        'new Claim("clinic_id",',
        'new Claim("device_id",',
        'new Claim("role", role)',
        'new Claim("scope", "clinic_sync:read")',
        '["scope"] = "clinic_sync:read"',
        '["device_id"] = deviceId.ToString("D")',
    ):
        assert claim in token_service, "Missing API JWT contract: " + claim
    assert "SecurityAlgorithms.RsaSha256" in token_service
    assert "TokenLifetimeSeconds = 300" in token_service

    assert 'input.DeviceId == Guid.Empty' in token_endpoint
    assert "db.TrustedDevices.FirstOrDefaultAsync(" in token_endpoint
    assert "x.DeviceId == input.DeviceId && x.Active" in token_endpoint
    assert "DeviceEndpoints.IsSecureTransport(context)" in token_endpoint
    assert "{'deviceId': deviceId}" in connector or "'deviceId': deviceId" in connector
    assert "response['deviceId'] != deviceId" in connector

    assert "DeviceSecretProtector.Protect" in devices
    assert "device_secret_requires_https" not in devices
    assert "IsSecureTransport(context)" in devices

    assert "journeyapps/powersync-service:1.29.1" in compose
    assert "journeyapps/powersync-service:latest" not in compose
    assert "jwks-synthetic:" in compose and "nginx:alpine" in compose
    assert "./jwks.json:/usr/share/nginx/html/jwks.json:ro" in compose
    assert "mongo-rs-init:" in compose and "--replSet" in compose
    assert "service_completed_successfully" in compose
    assert "profiles: [powersync-lab]" in compose
    assert "127.0.0.1:8088:80" in compose
    assert "internal: true" in compose
    assert "PS_LAB_JWT_SECRET" not in compose and "DENTAL_JWT_SECRET" not in compose
    assert "PS_LAB_JWT_SECRET" not in env and "DENTAL_JWT_SECRET" not in env

    assert "CREATE TABLE IF NOT EXISTS public.fake_patients" in sql
    assert "clinic_id UUID NOT NULL" in sql
    assert "fake_name TEXT NOT NULL CHECK (fake_name LIKE 'FAKE-%')" in sql
    assert "INSERT INTO public.fake_patients" not in sql
    assert "fake_events" not in sql
    assert "/api/v1/sync/jwks" in setup
    assert "jwks.json" in setup and "PowerSync" in setup
    assert "import argparse" in setup and "import base64" in setup
    assert "require_loopback_origin(BASE" in setup
    assert "private RSA parameters" in setup
    assert "ps.EncryptionOptions(key: keys.databaseKey)" in e2e
    assert "waitForFirstSync()" in e2e
    assert "disconnect()" in e2e
    assert "clinicOwnerApi.call" in e2e and "/devices/\${keys.deviceId}/revoke" in e2e
    assert "rejectedAfterRevocation" in e2e
    assert "FAKE-CLINIC-A-PATIENT" in e2e and "FAKE-CLINIC-B-PATIENT" in e2e
    assert "accountant" in e2e and "reception" in e2e
    print("PASS: synthetic PowerSync lab uses RS256/JWKS and signed clinic/scope/device/role filters")


if __name__ == "__main__":
    check()
