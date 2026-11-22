#!/usr/bin/env python3
"""Start/stop the isolated FAKE PowerSync E2E stack; no clinical data is used."""
import argparse
import base64
import json
import os
import secrets
import subprocess
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
LAB = ROOT / "infra" / "powersync-lab"
PROJECT = "dental-powersync-e2e"
BASE = os.environ.get("DENTAL_TEST_BASE", "http://127.0.0.1:5000").rstrip("/")


def api_call(method: str, path: str, token: str | None = None, data: dict | None = None):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    raw = json.dumps(data).encode("utf-8") if data is not None else None
    if raw is not None:
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(BASE + path, data=raw, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            payload = response.read()
            return json.loads(payload) if payload else None
    except urllib.error.HTTPError as error:
        body = error.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"API {method} {path} failed: HTTP {error.code} {body}") from error


def compose(*args: str) -> None:
    env = os.environ.copy()
    config = (LAB / "powersync.yaml").read_bytes()
    env["POWERSYNC_CONFIG_B64"] = base64.b64encode(config).decode("ascii")
    command = [
        "docker", "compose", "--project-name", PROJECT,
        "--env-file", str(LAB / ".env"),
        "-f", str(LAB / "compose.yaml"),
        "--profile", "powersync-lab", *args,
    ]
    subprocess.run(command, cwd=ROOT, env=env, check=True)


def clinic_identity(email: str, password: str) -> tuple[str, str]:
    login = api_call("POST", "/api/v1/auth/login", data={
        "email": email, "password": password,
    })
    me = api_call("GET", "/api/v1/me", login["accessToken"])
    clinic_id = str(uuid.UUID(me["clinicId"]))
    staff_id = str(uuid.UUID(me["id"]))
    return clinic_id, staff_id


def start() -> None:
    if (LAB / ".env").exists():
        stop()
    password = os.environ.get("DENTAL_BOOTSTRAP_PASSWORD")
    if not password:
        raise RuntimeError("DENTAL_BOOTSTRAP_PASSWORD is required")
    if not urllib.request.urlopen(BASE + "/health", timeout=5).status == 200:
        raise RuntimeError("Dental API health endpoint is not ready")

    # The PowerSync service receives public verification material only.
    jwks = api_call("GET", "/api/v1/sync/jwks")
    if not isinstance(jwks, dict) or not jwks.get("keys"):
        raise RuntimeError("Dental API did not publish a valid public JWKS")
    (LAB / "jwks.json").write_text(json.dumps(jwks, separators=(",", ":")), encoding="utf-8")
    os.chmod(LAB / "jwks.json", 0o644)

    clinic_a, staff_a = clinic_identity("clinic-a@example.invalid", password)
    clinic_b, staff_b = clinic_identity("clinic-b@example.invalid", password)
    clinic_a_dentist, staff_a_dentist = clinic_identity("staff-0@example.invalid", password)
    if clinic_a == clinic_b or staff_a == staff_b:
        raise RuntimeError("Synthetic clinics and staff must have distinct IDs")
    if clinic_a_dentist != clinic_a or staff_a_dentist == staff_a:
        raise RuntimeError("The synthetic dentist must be a different staff member in clinic A")

    lab_password = secrets.token_urlsafe(32)
    pg_uri = (
        "postgresql://fake_sync_admin:" + lab_password +
        "@postgres-synthetic:5432/powersync_fake"
    )
    (LAB / ".env").write_text(
        "PS_LAB_DB_PASSWORD=" + lab_password + "\n" +
        "PS_LAB_PG_URI=" + pg_uri + "\n",
        encoding="utf-8",
    )
    os.chmod(LAB / ".env", 0o600)

    try:
        compose("config", "--quiet")
        compose("up", "-d")
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline:
            try:
                with urllib.request.urlopen("http://127.0.0.1:8088/probes/liveness", timeout=3) as response:
                    if response.status == 200:
                        break
            except Exception:
                time.sleep(2)
        else:
            compose("logs", "--no-color", "powersync-synthetic")
            raise RuntimeError("PowerSync synthetic service did not become live")

        rows = [
            (str(uuid.uuid4()), clinic_a, staff_a, "FAKE-CLINIC-A-ONLY"),
            (str(uuid.uuid4()), clinic_b, staff_b, "FAKE-CLINIC-B-ONLY"),
            (str(uuid.uuid4()), clinic_a, staff_a_dentist, "FAKE-CLINIC-A-OTHER-STAFF-DECOY"),
            (str(uuid.uuid4()), clinic_a, staff_b, "FAKE-CROSS-CLINIC-STAFF-DECOY"),
            (str(uuid.uuid4()), clinic_b, staff_a, "FAKE-CROSS-CLINIC-DECOY"),
        ]
        values = ",\n".join(
            "('" + row_id + "','" + clinic_id + "','" + staff_id + "','" + label + "')"
            for row_id, clinic_id, staff_id, label in rows
        )
        sql = (
            "TRUNCATE TABLE public.fake_events; "
            "INSERT INTO public.fake_events (id, clinic_id, owner_id, fake_label) VALUES "
            + values + ";"
        )
        compose(
            "exec", "-T", "postgres-synthetic", "psql",
            "-U", "fake_sync_admin", "-d", "powersync_fake",
            "-v", "ON_ERROR_STOP=1", "-c", sql,
        )
        print("PASS: synthetic PowerSync service is live with two clinic/staff fixtures")
    except Exception:
        try:
            compose("logs", "--no-color")
        except Exception:
            pass
        raise


def stop() -> None:
    if (LAB / ".env").exists():
        try:
            compose("down", "--volumes", "--remove-orphans")
        finally:
            (LAB / ".env").unlink(missing_ok=True)
            (LAB / "jwks.json").unlink(missing_ok=True)
    else:
        (LAB / "jwks.json").unlink(missing_ok=True)


def logs() -> None:
    if (LAB / ".env").exists():
        compose("logs", "--no-color")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("start", "stop", "logs"))
    args = parser.parse_args()
    if args.action == "start":
        start()
    elif args.action == "logs":
        logs()
    else:
        stop()


if __name__ == "__main__":
    main()
