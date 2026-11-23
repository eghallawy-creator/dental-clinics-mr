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

format_paths = []
for fixture in manifest.get("formatFiles", []):
    fixture_path = (
        "/api/v1/patients/" + manifest["patientId"] +
        "/medical-files/" + fixture["fileId"]
    )
    status, fixture_payload, fixture_headers = request("GET", fixture_path, token)
    assert status == 200, f"restored {fixture['fileName']} was not downloadable: HTTP {status}"
    expected_fixture = base64.b64decode(fixture["payload"])
    assert fixture_payload == expected_fixture, f"restored {fixture['fileName']} bytes differ"
    assert hashlib.sha256(fixture_payload).hexdigest() == fixture["sha256"]
    assert fixture_headers.get("X-Content-Type-Options") == "nosniff"
    assert "no-store" in fixture_headers.get("Cache-Control", "")
    assert fixture_headers.get("Pragma") == "no-cache"
    format_paths.append(fixture_path)

tus_path = None
if manifest.get("tusFileId"):
    tus_path = (
        "/api/v1/patients/" + manifest["patientId"] +
        "/medical-files/" + manifest["tusFileId"]
    )
    status, tus_payload, tus_headers = request("GET", tus_path, token)
    assert status == 200, f"restored TUS medical file was not downloadable: HTTP {status}"
    expected_tus = base64.b64decode(manifest["tusPayload"])
    assert tus_payload == expected_tus, "restored TUS file bytes differ from the pre-backup payload"
    assert hashlib.sha256(tus_payload).hexdigest() == manifest["tusSha256"]
    assert tus_headers.get("X-Content-Type-Options") == "nosniff"
    assert "no-store" in tus_headers.get("Cache-Control", "")
    assert tus_headers.get("Pragma") == "no-cache"

# The same restore must preserve both clinics' independent objects and tenant
# boundaries. The fixture is created by smoke_api.py using synthetic bytes only.
clinic_b_patient_id = manifest.get("clinicBPatientId")
clinic_b_file_id = manifest.get("clinicBFileId")
if clinic_b_patient_id and clinic_b_file_id:
    status, login_body, _ = request("POST", "/api/v1/auth/login", body={
        "email": "clinic-b@example.invalid",
        "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
    })
    assert status == 200, f"clinic B login failed after restore: HTTP {status}"
    token_b = json.loads(login_body)["accessToken"]

    clinic_b_path = (
        "/api/v1/patients/" + clinic_b_patient_id +
        "/medical-files/" + clinic_b_file_id
    )
    status, clinic_b_payload, clinic_b_headers = request("GET", clinic_b_path, token_b)
    assert status == 200, f"clinic B restored medical file was not downloadable: HTTP {status}"
    assert clinic_b_payload == expected, "clinic B restored file bytes differ from the pre-backup payload"
    assert hashlib.sha256(clinic_b_payload).hexdigest() == manifest["sha256"]
    assert clinic_b_headers.get("X-Content-Type-Options") == "nosniff"
    assert "no-store" in clinic_b_headers.get("Cache-Control", "")
    assert clinic_b_headers.get("Pragma") == "no-cache"

    status, _, _ = request("GET", clinic_b_path, token)
    assert status == 404, "clinic A must not read clinic B's restored medical file"
    status, _, _ = request("GET", path, token_b)
    assert status == 404, "clinic B must not read clinic A's restored medical file"
    if tus_path is not None:
        status, _, _ = request("GET", tus_path, token_b)
        assert status == 404, "clinic B must not read clinic A's restored TUS medical file"
    for fixture_path in format_paths:
        status, _, _ = request("GET", fixture_path, token_b)
        assert status == 404, "clinic B must not read clinic A's restored medical format fixture"

print("PASS: Restic-restored PNG/JPEG/PDF/DICOM and TUS objects remain byte-identical, SHA-256 verified and isolated across clinics.")
manifest_path.unlink(missing_ok=True)
