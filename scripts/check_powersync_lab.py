#!/usr/bin/env python3
"""Static FAKE-only safety checks; NOT a clinical security audit or sync test."""
from pathlib import Path
import re


EXPECTED_QUERY = (
    "SELECT id, fake_name, fake_phone, created_at FROM fake_patients "
    "WHERE clinic_id = auth.parameter('clinic_id') AND auth.parameter('scope') = 'sync' AND "
    "auth.parameter('role') IN ('owner', 'dentist', 'assistant', 'reception')"
)


def validate_query(query: str) -> None:
    """Fail closed if a future edit broadens or removes clinic/role restrictions."""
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
    token_service = (root / "backend/Dental.Api/PowerSyncTokenService.cs").read_text(encoding="utf-8")
    endpoints = (root / "backend/Dental.Api/PowerSyncEndpoints.cs").read_text(encoding="utf-8")
    program = (root / "backend/Dental.Api/Program.cs").read_text(encoding="utf-8")
    e2e_helper = (root / "scripts/prepare_powersync_e2e.py").read_text(encoding="utf-8")

    queries = re.findall(r"(?m)^\s*-\s*(SELECT\s+[^\n]+)", rules, flags=re.I)
    assert len(queries) == 1, "Expected exactly one explicit FAKE-only stream query"
    validate_query(queries[0])
    assert not re.search(r"(?m)^\s+query\s*:", rules), "No secondary sync queries allowed"
    assert "edition: 3" in rules
    assert "auth.parameter('clinic_id')" in rules
    assert "auth.parameter('role')" in rules
    assert "auth.parameter('scope') = 'sync'" in rules
    assert "port: 80" in rules and "disable_telemetry_sharing: true" in rules
    assert "jwks_uri: http://jwks-synthetic/jwks.json" in rules
    assert 'audience: ["dental-powersync"]' in rules
    assert "auth.user_id()" not in rules
    assert "supabase:" not in rules and "PS_LAB_JWT_SECRET" not in rules

    # Keep the synthetic stream's JWT contract aligned with the API issuer.
    for claim in (
        'new Claim("clinic_id",',
        'new Claim("device_id",',
        'new Claim("role", role)',
        'new Claim("scope", "sync")',
    ):
        assert claim in token_service, "Missing API JWT claim: " + claim
    assert "ExportParameters(includePrivateParameters: false)" in token_service
    assert "TokenLifetimeSeconds = 300" in token_service
    assert "!SyncDeviceRules.CanSyncRole(role)" in token_service
    assert endpoints.count("FindActiveSyncStaff(db, clinicId, staffId)") == 2
    assert "staff.Active" in endpoints
    assert "clinic.Status == ClinicStatuses.Active" in endpoints
    assert "activeStaff.Role" in endpoints
    for tenant_scoped_lookup in (
        'x.Id == deviceId && x.TenantId == clinicId.ToString("D")',
        'x.Id == input.DeviceId && x.TenantId == clinicId.ToString("D")',
    ):
        assert tenant_scoped_lookup in endpoints, (
            "Device lookup must include the authenticated clinic: " + tenant_scoped_lookup
        )
    assert "FirstOrDefaultAsync(x => x.Id == deviceId);" not in endpoints
    assert endpoints.count('RequireRateLimiting("sync-token")') == 2
    assert 'o.AddPolicy("sync-token"' in program and "PermitLimit=30" in program

    # Do not destroy an existing local lab when a new start is requested.
    assert 'if (LAB / ".env").exists():\\n        raise RuntimeError' in e2e_helper
    assert 'os.chmod(LAB / ".env", 0o600)' in e2e_helper
    assert "cleanup_succeeded" in e2e_helper

    assert "powersync_fake" in compose and "dental_demo" not in compose
    assert "127.0.0.1:8088:80" in compose
    assert "/probes/liveness" in compose
    assert "journeyapps/powersync-service:1.29.1" in compose
    assert "journeyapps/powersync-service:latest" not in compose
    assert "jwks-synthetic:" in compose and "nginx:alpine" in compose
    assert "./jwks.json:/usr/share/nginx/html/jwks.json:ro" in compose
    assert "service_healthy" in compose
    assert "internal: true" in compose
    assert "mongo-rs-init:" in compose and "--replSet" in compose
    assert "service_completed_successfully" in compose
    assert "profiles: [powersync-lab]" in compose
    assert "PS_LAB_JWT_SECRET" not in compose

    assert "CREATE TABLE IF NOT EXISTS public.fake_patients" in sql
    assert "clinic_id UUID NOT NULL" in sql
    assert "fake_name TEXT NOT NULL CHECK (fake_name LIKE 'FAKE-%')" in sql
    assert "INSERT INTO public.fake_patients" not in sql
    assert "Table.localOnly('fake_events'" in flutter, (
        "Existing standalone Flutter FAKE lab must stay local-only"
    )
    print("PASS: synthetic PowerSync stream is scoped by signed clinic, scope and role claims")


if __name__ == "__main__":
    check()
