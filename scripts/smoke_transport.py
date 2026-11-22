#!/usr/bin/env python3
"""Production HTTPS/proxy/cache checks against a disposable configured database."""
import http.client
import json
import os
import pathlib
import socket
import subprocess
import time

API = pathlib.Path("backend/Dental.Api/bin/Release/net10.0/Dental.Api.dll").resolve()
REPORTS = pathlib.Path("artifacts/transport")
REPORTS.mkdir(parents=True, exist_ok=True)


def request(port, path, headers=None, source=None):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=5,
        source_address=(source, 0) if source else None)
    try:
        connection.request("GET", path, headers=headers or {})
        response = connection.getresponse()
        return response.status, dict(response.getheaders()), response.read()
    finally:
        connection.close()


for trusted in ("", "127.0.0.1"):
    with socket.socket() as reservation:
        reservation.bind(("127.0.0.1", 0))
        port = reservation.getsockname()[1]
    environment = dict(os.environ, ASPNETCORE_ENVIRONMENT="Production",
        ASPNETCORE_URLS=f"http://127.0.0.1:{port}", DENTAL_TRUSTED_PROXY_IPS=trusted)
    # The runtime process must not need privileged provisioning credentials.
    environment.pop("ConnectionStrings__Migrator", None)
    log_path = REPORTS / ("trusted-proxy.log" if trusted else "no-proxy.log")
    with log_path.open("wb") as log:
        process = subprocess.Popen(["dotnet", str(API)], env=environment, stdout=log, stderr=log)
        try:
            for _ in range(60):
                if process.poll() is not None:
                    raise AssertionError(f"Production API exited; inspect {log_path}")
                try:
                    if request(port, "/health")[0] == 200:
                        break
                except (OSError, http.client.HTTPException):
                    pass
                time.sleep(0.25)
            else:
                raise AssertionError("Production API did not become live")

            assert request(port, "/health/ready")[0] == 200
            code, headers, body = request(port, "/api/v1/patients")
            assert code == 400 and json.loads(body)["error"] == "https_required"
            assert "no-store" in headers.get("Cache-Control", "")
            spoof = {"X-Forwarded-Proto": "https", "X-Forwarded-For": "192.0.2.10"}
            code, headers, _ = request(port, "/api/v1/patients", spoof)
            assert code == (401 if trusted else 400), (trusted, code)
            assert "no-store" in headers.get("Cache-Control", "")
            if trusted:
                # A peer outside the explicit allowlist cannot claim TLS using headers.
                code, _, _ = request(port, "/api/v1/patients", spoof, "127.0.0.2")
                assert code == 400, code
            print("PASS: production HTTPS enforcement, no-store and explicit proxy trust:", trusted or "disabled")
        finally:
            process.terminate()
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=5)
