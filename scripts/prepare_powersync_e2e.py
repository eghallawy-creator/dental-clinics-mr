#!/usr/bin/env python3
"""Start/stop the isolated FAKE PowerSync E2E stack; no clinical data is used."""
import argparse
import base64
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
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[1]
LAB = ROOT / "infra" / "powersync-lab"
PROJECT = "dental-powersync-e2e"
BASE = os.environ.get("DENTAL_TEST_BASE", "http://127.0.0.1:5000").rstrip("/")
POWERSYNC_ENDPOINT = os.environ.get(
    "DENTAL_POWERSYNC_ENDPOINT", "http://127.0.0.1:8088"
).rstrip("/")


def require_loopback_origin(value: str, name: str) -> None:
    parsed = urlsplit(value)
    if (
        parsed.scheme not in ("http", "https")
        or parsed.hostname not in ("localhost", "127.0.0.1", "::1")
        or parsed.username is not None
        or parsed.password is not None
        or parsed.query
        or parsed.fragment
    ):
        raise RuntimeError(
            f"{name} must be a loopback-only HTTP(S) origin for the synthetic lab."
        )


require_loopback_origin(BASE, "DENTAL_TEST_BASE")
require_loopback_origin(POWERSYNC_ENDPOINT, "DENTAL_POWERSYNC_ENDPOINT")
if POWERSYNC_ENDPOINT != "http://127.0.0.1:8088":
    raise RuntimeError("The synthetic PowerSync endpoint must be http://127.0.0.1:8088")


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


def clinic_identity(email: str, password: str) -> tuple[str, str, str]:
    login = api_call("POST", "/api/v1/auth/login", data={
        "email": email, "password": password,
    })
    me = api_call("GET", "/api/v1/me", login["accessToken"])
    clinic_id = str(uuid.UUID(me["clinicId"]))
    staff_id = str(uuid.UUID(me["id"]))
    return clinic_id, staff_id, str(me["role"])


def start() -> None:
    if (LAB / ".env").exists():
        raise RuntimeError(
            "A synthetic PowerSync lab already exists; inspect it and run the explicit stop command before starting again"
        )
    password = os.environ.get("DENTAL_BOOTSTRAP_PASSWORD")
    if not password:
        raise RuntimeError("DENTAL_BOOTSTRAP_PASSWORD is required")
    with urllib.request.urlopen(BASE + "/health", timeout=5) as health:
        if health.status != 200:
            raise RuntimeError("Dental API health endpoint is not ready")

    # The PowerSync service receives public verification material only.
    jwks = api_call("GET", "/api/v1/sync/jwks")
    if not isinstance(jwks, dict) or not jwks.get("keys"):
        raise RuntimeError("Dental API did not publish a valid public JWKS")
    for key in jwks["keys"]:
        if key.get("kty") != "RSA" or key.get("alg") != "RS256" or key.get("use") != "sig":
            raise RuntimeError("The synthetic lab requires public RS256 signing keys")
        if any(secret_name in key for secret_name in ("d", "p", "q", "dp", "dq", "qi", "oth")):
            raise RuntimeError("Refusing to copy private RSA parameters into the lab JWKS")
    clinic_a, staff_a, role_a = clinic_identity("clinic-a@example.invalid", password)
    clinic_b, staff_b, role_b = clinic_identity("clinic-b@example.invalid", password)
    clinic_a_dentist, staff_a_dentist, role_dentist = clinic_identity(
        "staff-0@example.invalid", password
    )
    clinic_a_assistant, staff_a_assistant, role_assistant = clinic_identity(
        "staff-1@example.invalid", password
    )
    clinic_a_accountant, staff_a_accountant, role_accountant = clinic_identity(
        "staff-3@example.invalid", password
    )
    clinic_a_reception, staff_a_reception, role_reception = clinic_identity(
        "staff-2@example.invalid", password
    )
    if clinic_a == clinic_b or staff_a == staff_b:
        raise RuntimeError("Synthetic clinics and staff must have distinct IDs")
    if role_a != "owner" or role_b != "owner":
        raise RuntimeError("Both synthetic clinic accounts must be owners")
    if clinic_a_dentist != clinic_a or role_dentist != "dentist":
        raise RuntimeError("The synthetic dentist must belong to clinic A")
    if clinic_a_assistant != clinic_a or role_assistant != "assistant":
        raise RuntimeError("The synthetic assistant must belong to clinic A")
    if clinic_a_accountant != clinic_a or role_accountant != "accountant":
        raise RuntimeError("The synthetic accountant must belong to clinic A")
    if clinic_a_reception != clinic_a or role_reception != "reception":
        raise RuntimeError("The synthetic receptionist must belong to clinic A")
    if len({staff_a, staff_a_dentist, staff_a_assistant, staff_a_accountant, staff_a_reception, staff_b}) != 6:
        raise RuntimeError("Synthetic staff identities must be distinct")

    lab_password = secrets.token_urlsafe(32)
    pg_uri = (
        "postgresql://fake_sync_admin:" + lab_password +
        "@postgres-synthetic:5432/powersync_fake"
    )
    try:
        (LAB / ".env").write_text(
            "PS_LAB_DB_PASSWORD=" + lab_password + "\n" +
            "PS_LAB_PG_URI=" + pg_uri + "\n",
            encoding="utf-8",
        )
        os.chmod(LAB / ".env", 0o600)
        (LAB / "jwks.json").write_text(
            json.dumps(jwks, separators=(",", ":")), encoding="utf-8"
        )
        os.chmod(LAB / "jwks.json", 0o644)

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
            (str(uuid.uuid4()), clinic_a, "FAKE-CLINIC-A-PATIENT", "FAKE-5550001"),
            (str(uuid.uuid4()), clinic_b, "FAKE-CLINIC-B-PATIENT", "FAKE-5550002"),
        ]
        values = ",\n".join(
            "('" + row_id + "','" + clinic_id + "','" + name + "','" + phone + "')"
            for row_id, clinic_id, name, phone in rows
        )
        sql = (
            "TRUNCATE TABLE public.fake_patients; "
            "INSERT INTO public.fake_patients (id, clinic_id, fake_name, fake_phone) VALUES "
            + values + ";"
        )
        compose(
            "exec", "-T", "postgres-synthetic", "psql",
            "-U", "fake_sync_admin", "-d", "powersync_fake",
            "-v", "ON_ERROR_STOP=1", "-c", sql,
        )
        print("PASS: synthetic PowerSync service is live with clinic and role-scoped patient fixtures")
    except Exception:
        cleanup_succeeded = False
        if (LAB / ".env").exists():
            try:
                compose("logs", "--no-color")
            except Exception:
                pass
            try:
                compose("down", "--volumes", "--remove-orphans")
                cleanup_succeeded = True
            except Exception:
                pass
        if cleanup_succeeded:
            (LAB / ".env").unlink(missing_ok=True)
            (LAB / "jwks.json").unlink(missing_ok=True)
        elif (LAB / ".env").exists():
            print("WARNING: cleanup could not be confirmed; keep .env and jwks.json and retry the explicit stop command")
        raise


def stop() -> None:
    if (LAB / ".env").exists():
        # Keep credentials and JWKS on failure so cleanup can be retried safely.
        compose("down", "--volumes", "--remove-orphans")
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
