#!/usr/bin/env python3
"""Verify a previously uploaded synthetic medical file after SeaweedFS volume restore."""
import base64
import hashlib
import json
import os
from pathlib import Path
import urllib.error
import urllib.request

base = os.environ.get("DENTAL_TEST_BASE", "http://127.0.0.1:5000")
manifest_path = Path(os.environ["DENTAL_RESTORE_MANIFEST"])
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))


def request(method: str, path: str, token: str | None = None, body: dict | None = None):
    headers = {"Accept": "*/*"}
    if token:
        headers["Authorization"] = "Bearer " + token
    raw = None
    if body is not None:
        raw = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(base + path, data=raw, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=20) as response:
            return response.status, response.read(), dict(response.headers)
    except urllib.error.HTTPError as error:
        return error.code, error.read(), dict(error.headers)


status, login_body, _ = request("POST", "/api/v1/auth/login", body={
    "email": "clinic-a@example.invalid",
    "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
})
assert status == 200, f"login failed after restore: HTTP {status}"
token = json.loads(login_body)["accessToken"]

path = "/api/v1/patients/" + manifest["patientId"] + "/medical-files/" + manifest["fileId"]
status, payload, headers = request("GET", path, token)
assert status == 200, f"restored medical file was not downloadable: HTTP {status}"
expected = base64.b64decode(manifest["payload"])
assert payload == expected, "restored medical file bytes differ from the pre-backup payload"
assert hashlib.sha256(payload).hexdigest() == manifest["sha256"]
assert headers.get("X-Content-Type-Options") == "nosniff"
assert "no-store" in headers.get("Cache-Control", "")
assert headers.get("Pragma") == "no-cache"
print("PASS: API metadata still resolves the Restic-restored SeaweedFS medical object; SHA-256 matches.")
manifest_path.unlink(missing_ok=True)
