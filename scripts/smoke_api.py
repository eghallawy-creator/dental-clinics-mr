#!/usr/bin/env python3
"""Black-box API smoke test with synthetic data only (no external packages)."""
import json
import base64
import hashlib
import os
import signal
import subprocess
import time
from pathlib import Path
import uuid
import urllib.parse
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

base = os.environ.get("DENTAL_TEST_BASE", "http://127.0.0.1:5000")

def call(method, path, token=None, data=None):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    raw = None
    if data is not None:
        raw = json.dumps(data).encode("utf-8")
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(base + path, data=raw, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            payload = response.read()
            return response.status, json.loads(payload) if payload else None
    except urllib.error.HTTPError as e:
        payload = e.read()
        return e.code, json.loads(payload) if payload else None

def call_bytes(method, path, token=None, raw=None, content_type=None, extra_headers=None):
    headers = {"Accept": "*/*"}
    if token:
        headers["Authorization"] = "Bearer " + token
    if content_type:
        headers["Content-Type"] = content_type
    if extra_headers:
        headers.update(extra_headers)
    request = urllib.request.Request(base + path, data=raw, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status, response.read(), dict(response.headers)
    except urllib.error.HTTPError as error:
        return error.code, error.read(), dict(error.headers)

def tus_metadata(values):
    return ",".join(
        key + " " + base64.b64encode(str(value).encode("utf-8")).decode("ascii")
        for key, value in values.items()
    )

def jwt_claims(token):
    payload = token.split(".")[1]
    payload += "=" * (-len(payload) % 4)
    return json.loads(base64.urlsafe_b64decode(payload.encode("ascii")))

def expect(code, actual, label):
    assert code == actual, f"{label}: expected {code}, got {actual}"
    print("PASS:", label)

def api_is_healthy():
    try:
        with urllib.request.urlopen(base + "/health", timeout=1) as response:
            return response.status == 200
    except Exception:
        return False


def restart_api_process():
    pid_file_value = os.environ.get("DENTAL_API_PID_FILE")
    api_dll_value = os.environ.get("DENTAL_API_DLL")
    if not pid_file_value or not api_dll_value:
        raise AssertionError(
            "TUS process-restart acceptance requires DENTAL_API_PID_FILE and DENTAL_API_DLL"
        )

    pid_file = Path(pid_file_value)
    old_pid = int(pid_file.read_text(encoding="utf-8").strip())
    try:
        os.kill(old_pid, signal.SIGTERM)
    except ProcessLookupError:
        pass

    deadline = time.monotonic() + 20
    while api_is_healthy() and time.monotonic() < deadline:
        time.sleep(0.25)

    if api_is_healthy():
        try:
            os.kill(old_pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        time.sleep(0.5)
    if api_is_healthy():
        raise AssertionError("The old API process still owns the health endpoint")

    api_dll = Path(api_dll_value).resolve()
    if not api_dll.is_file():
        raise AssertionError(f"Built API assembly is missing: {api_dll}")
    log_path = Path(os.environ.get("DENTAL_API_LOG", "/tmp/dental-api.log"))
    log_path.parent.mkdir(parents=True, exist_ok=True)

    with log_path.open("ab", buffering=0) as log:
        process = subprocess.Popen(
            ["dotnet", str(api_dll)],
            cwd=str(Path(os.environ.get("DENTAL_API_WORKING_DIRECTORY", Path.cwd())).resolve()),
            env=os.environ.copy(),
            stdout=log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
    pid_file.write_text(str(process.pid) + "\n", encoding="utf-8")

    for _ in range(60):
        if process.poll() is not None:
            raise AssertionError("Restarted API exited before becoming healthy; inspect DENTAL_API_LOG")
        if api_is_healthy():
            print("PASS: API process restarted while preserving the persistent TUS staging directory")
            return
        time.sleep(1)

    process.terminate()
    raise AssertionError("Restarted API did not become healthy within 60 seconds")


def login(email):
    status, result = call("POST", "/api/v1/auth/login", data={
        "email": email, "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
    })
    expect(200, status, "login " + email)
    return result["accessToken"]

expect(200, call("GET", "/health")[0], "health")
expect(401, call("GET", "/api/v1/patients")[0], "anonymous patient list denied")
expect(401, call("POST", "/api/v1/auth/login", data={
    "email": "clinic-a@example.invalid", "password": "wrongpassword",
})[0], "invalid password denied")

a = login("clinic-a@example.invalid")
b = login("clinic-b@example.invalid")
assert call("GET", "/api/v1/me", a)[1]["clinicId"] != call("GET", "/api/v1/me", b)[1]["clinicId"]

op_id = str(uuid.uuid4())
data = {"operationId": op_id, "name": "Synthetic Patient A", "phone": "0000"}
status, result = call("POST", "/api/v1/patients", a, data)
expect(201, status, "create patient in clinic A")
patient_a = result["id"]
expect(200, call("POST", "/api/v1/patients", a, data)[0], "patient idempotent retry")
expect(200, call("GET", "/api/v1/patients/" + patient_a, a)[0], "clinic A reads own patient")
expect(404, call("GET", "/api/v1/patients/" + patient_a, b)[0], "clinic B cannot read patient A")
expect(404, call("POST", "/api/v1/visits", b, {
    "patientId": patient_a, "toothFdi": 36, "note": "Should not be accepted",
})[0], "clinic B cannot create visit on patient A")
expect(404, call("POST", "/api/v1/invoices", b, {
    "operationId": str(uuid.uuid4()), "patientId": patient_a, "description": "Forbidden", "totalMru": 100,
})[0], "clinic B cannot invoice patient A")

status, result = call("POST", "/api/v1/patients", b, {
    "operationId": str(uuid.uuid4()), "name": "Synthetic Patient B", "phone": "",
})
expect(201, status, "create patient in clinic B")
patient_b = result["id"]
expect(404, call("GET", "/api/v1/patients/" + patient_b, a)[0], "clinic A cannot read patient B")
assert len(call("GET", "/api/v1/patients", a)[1]) == 1
assert len(call("GET", "/api/v1/patients", b)[1]) == 1

# Experimental synthetic-only PNG gallery (no real patient images or X-rays).
# Generated 24x24 pixel graphic; this fixture is not copied from Apexo.
synthetic_png = (
    "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAIAAABvFaqvAAAAOElEQVR4nGN49OoLVRDDCDFIrn8BHH3aHwlHuMRHokHEaEYWH4kGDb5YG3wGUYKGsUEAHA0bzE4TNDUAAAAASUVORK5CYII="
)
synthetic_png_bytes = base64.b64decode(synthetic_png)

images_a = "/api/v1/demo/patients/" + patient_a + "/images"
image_input = {
    "operationId": str(uuid.uuid4()), "mimeType": "image/png",
    "base64Data": synthetic_png,
    "caption": "SYNTHETIC TEST PATTERN - NO PATIENT DATA",
}
code, image_record = call("POST", images_a, a, image_input)
expect(201, code, "authorized clinician creates synthetic PNG")
image_id = image_record["id"]
expect(200, call("POST", images_a, a, image_input)[0],
       "synthetic image creation retry returns original record")
expect(409, call("POST", images_a, a,
                 dict(image_input, caption="CHANGED TEST CAPTION"))[0],
       "image operation UUID cannot silently change caption")
expect(400, call("POST", images_a, a,
                 dict(image_input, operationId=str(uuid.uuid4()),
                      mimeType="image/svg+xml"))[0],
       "SVG image rejected")
expect(400, call("POST", images_a, a,
                 dict(image_input, operationId=str(uuid.uuid4()),
                      base64Data="NOT_AN_IMAGE"))[0],
       "corrupt PNG bytes rejected")
code, listed_images = call("GET", images_a, a)
expect(200, code, "authorized clinician lists own synthetic images")
assert len(listed_images) == 1 and listed_images[0]["id"] == image_id
assert "base64Data" not in listed_images[0], "image bytes must not be listed"
code, preview = call("GET", images_a + "/" + image_id, a)
expect(200, code, "authorized clinician previews synthetic PNG")
assert preview["base64Data"] == synthetic_png
assert len(preview["sha256Hex"]) == 64
expect(401, call("GET", images_a)[0],
       "anonymous synthetic image access denied")
expect(404, call("GET", images_a, b)[0],
       "other clinic cannot list clinic A synthetic images")
expect(404, call("GET", images_a + "/" + image_id, b)[0],
       "other clinic cannot read clinic A synthetic PNG")
expect(404, call("POST", images_a, b,
                 dict(image_input, operationId=str(uuid.uuid4())))[0],
       "other clinic cannot upload to clinic A patient")
expect(200, call("GET",
                 "/api/v1/demo/patients/" + patient_b + "/images", b)[0],
       "other clinic may list only its own synthetic images")
code, image_audit = call("GET", "/api/v1/audit/events?limit=100", a)
expect(200, code, "owner can audit synthetic image reads")
assert any(e["action"] == "synthetic_image.read" and
           e["subjectId"] == image_id for e in image_audit)
assert all("base64Data" not in event and "pngBytes" not in event
           for event in image_audit), "audit must exclude image bytes"

expect(201, call("POST", "/api/v1/visits", a, {
    "patientId": patient_a, "toothFdi": 36, "note": "Synthetic note",
})[0], "new clinical visit")
expect(200, call("GET", "/api/v1/patients/" + patient_a + "/visits", a)[0], "read own visits")
expect(404, call("GET", "/api/v1/patients/" + patient_a + "/visits", b)[0], "cross-tenant visit isolation")


# Firely .NET SDK: FHIR R4 Patient serialization, development + same-clinic only.
code, fhir = call("GET", "/api/v1/patients/" + patient_a + "/fhir-preview", a)
expect(200, code, "authenticated FHIR R4 patient preview")
assert fhir["resourceType"] == "Patient" and fhir["id"] == patient_a
expect(404, call("GET", "/api/v1/patients/" + patient_a + "/fhir-preview", b)[0],
       "cross-clinic FHIR preview denied")

# Private object storage API: real SeaweedFS S3 round-trip with SSE-S3 enabled in CI.
medical_path_a = "/api/v1/patients/" + patient_a + "/medical-files"
medical_operation = str(uuid.uuid4())
medical_headers = {
    "X-Operation-Id": medical_operation,
    "X-File-Name": "folder\\synthetic-xray.png",
}
code, upload_body, upload_headers = call_bytes("POST", medical_path_a, a, synthetic_png_bytes, "image/png", medical_headers)
expect(201, code, "clinic A uploads a synthetic PNG to private SeaweedFS storage")
medical_record = json.loads(upload_body)
medical_file_id = medical_record["id"]
assert "no-store" in upload_headers.get("Cache-Control", "")
assert medical_record["sha256Hex"] and len(medical_record["sha256Hex"]) == 64
code, retry_body, _ = call_bytes("POST", medical_path_a, a, synthetic_png_bytes, "image/png", medical_headers)
expect(200, code, "medical file upload is idempotent")
assert json.loads(retry_body)["id"] == medical_file_id
code, _, _ = call_bytes("POST", medical_path_a, a, synthetic_png_bytes, "image/png", {
    "X-Operation-Id": medical_operation, "X-File-Name": "changed-name.png"
})
expect(409, code, "medical file retry cannot change the original filename")
changed_png_bytes = b"\x89PNG\r\n\x1a\n" + b"DIFFERENT SYNTHETIC CONTENT"
code, _, _ = call_bytes("POST", medical_path_a, a, changed_png_bytes, "image/png", medical_headers)
expect(409, code, "medical file retry cannot change the original file bytes")
code, _, _ = call_bytes("POST", medical_path_a, a, synthetic_png_bytes, "image/svg+xml", {
    "X-Operation-Id": str(uuid.uuid4()), "X-File-Name": "unsafe.svg"
})
expect(415, code, "medical file MIME must match its detected signature")
code, _, _ = call_bytes("POST", medical_path_a, a, b"not an image", "image/png", {
    "X-Operation-Id": str(uuid.uuid4()), "X-File-Name": "bad.png"
})
expect(400, code, "medical file content signature is validated")
code, _, _ = call_bytes("POST", medical_path_a, a, synthetic_png_bytes, "image/png", {
    "X-Operation-Id": str(uuid.uuid4()), "X-File-Name": "synthetic-xray.exe"
})
expect(415, code, "medical file extension must match the detected PNG signature")

# The standard EICAR antivirus test signature is harmless test data. Embed it
# after a PNG signature so format detection passes and ClamAV must reject it.
eicar_test_bytes = (
    b"\x89PNG\r\n\x1a\n"
    + b"X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"
)
code, eicar_body, _ = call_bytes("POST", medical_path_a, a, eicar_test_bytes, "image/png", {
    "X-Operation-Id": str(uuid.uuid4()), "X-File-Name": "synthetic-eicar-test.png"
})
expect(422, code, "ClamAV rejects the harmless EICAR test signature before object persistence")
assert b"medical_file_rejected_by_antivirus" in eicar_body
code, medical_list_body, medical_list_headers = call_bytes("GET", medical_path_a, a)
expect(200, code, "clinic A lists its medical file metadata")
medical_list = json.loads(medical_list_body)
assert "no-store" in medical_list_headers.get("Cache-Control", "")
assert len(medical_list) == 1 and medical_list[0]["id"] == medical_file_id
assert medical_list[0]["originalFileName"] == "synthetic-xray.png"
assert "objectKey" not in medical_list[0] and "storageKey" not in medical_list[0]
code, medical_bytes, medical_response_headers = call_bytes(
    "GET", medical_path_a + "/" + medical_file_id, a)
expect(200, code, "clinic A downloads its medical file through the API")
assert medical_bytes == synthetic_png_bytes
assert medical_response_headers.get("X-Content-Type-Options") == "nosniff"
assert "no-store" in medical_response_headers.get("Cache-Control", "")
assert medical_response_headers.get("Pragma") == "no-cache"

# Format fixtures are uploaded through TUS below so the direct-upload rate limit
# remains representative of a clinic user's normal traffic.
format_records = []

# Preserve a synthetic API-level restore fixture. The workflow restores SeaweedFS
# while PostgreSQL/API stay online, then verifies this same medical-file record.
restore_manifest_path = os.environ.get("DENTAL_RESTORE_MANIFEST")
if restore_manifest_path:
    restore_manifest = Path(restore_manifest_path)
    restore_manifest.parent.mkdir(parents=True, exist_ok=True)
    restore_manifest.write_text(json.dumps({
        "patientId": patient_a,
        "fileId": medical_file_id,
        "payload": base64.b64encode(synthetic_png_bytes).decode("ascii"),
        "sha256": hashlib.sha256(synthetic_png_bytes).hexdigest(),
        "formatFiles": format_records,
    }), encoding="utf-8")
    if os.name == "posix":
        restore_manifest.chmod(0o600)
expect(401, call_bytes("GET", medical_path_a + "/" + medical_file_id)[0],
       "anonymous medical file download denied")
expect(404, call("GET", medical_path_a, b)[0],
       "clinic B cannot list clinic A medical files")
expect(404, call_bytes("GET", medical_path_a + "/" + medical_file_id, b)[0],
       "clinic B cannot download clinic A medical files")
expect(404, call_bytes("POST", medical_path_a, b, synthetic_png_bytes, "image/png", {
    "X-Operation-Id": str(uuid.uuid4()), "X-File-Name": "foreign.png"
})[0], "clinic B cannot upload to clinic A patient")
# Resumable tus upload: split the payload, resume from the server offset,
# finalize only after ClamAV, then verify tenant isolation and idempotency.
clinic_a_id = jwt_claims(a)["clinic_id"]
actor_a_id = jwt_claims(a)["sub"]
tus_base = "/api/v1/patients/" + patient_a + "/medical-file-uploads"
tus_payload = synthetic_png_bytes + (b"\x00" * (2 * 1024 * 1024 + 123))
tus_operation = str(uuid.uuid4())
tus_values = {
    "clinicId": clinic_a_id,
    "patientId": patient_a,
    "actorId": actor_a_id,
    "operationId": tus_operation,
    "filename": "resumable-synthetic-xray.png",
    "contentType": "image/png",
    "sha256": hashlib.sha256(tus_payload).hexdigest(),
}

# Exercise the other supported signatures through the same authenticated,
# resumable path without exhausting the stricter direct-upload rate limit.
format_fixtures = [
    ("synthetic-photo.jpg", "image/jpeg", b"\xff\xd8\xff\xe0SYNTHETIC-JPEG\xff\xd9"),
    ("synthetic-report.pdf", "application/pdf", b"%PDF-1.7\n% SYNTHETIC PDF TEST\n%%EOF\n"),
    ("synthetic-radiograph.dcm", "application/dicom", bytes(128) + b"DICM" + b"SYNTHETIC DICOM TEST DATA"),
]
for fixture_name, fixture_type, fixture_bytes in format_fixtures:
    fixture_operation = str(uuid.uuid4())
    fixture_values = {
        "clinicId": clinic_a_id,
        "patientId": patient_a,
        "actorId": actor_a_id,
        "operationId": fixture_operation,
        "filename": fixture_name,
        "contentType": fixture_type,
        "sha256": hashlib.sha256(fixture_bytes).hexdigest(),
    }
    fixture_headers = {
        "Tus-Resumable": "1.0.0",
        "Upload-Length": str(len(fixture_bytes)),
        "Upload-Metadata": tus_metadata(fixture_values),
    }
    code, _, fixture_response_headers = call_bytes(
        "POST", tus_base, a, extra_headers=fixture_headers)
    expect(201, code, "create TUS upload for " + fixture_type + " fixture")
    fixture_location = next(
        (value for key, value in fixture_response_headers.items() if key.lower() == "location"), None)
    assert fixture_location, fixture_response_headers
    fixture_path = urllib.parse.urlparse(fixture_location).path if "://" in fixture_location else fixture_location
    if not fixture_path.startswith("/"):
        fixture_path = "/" + fixture_path
    fixture_upload_id = fixture_path.rstrip("/").split("/")[-1]
    fixture_checksum = base64.b64encode(hashlib.sha1(fixture_bytes).digest()).decode("ascii")
    code, _, _ = call_bytes(
        "PATCH", fixture_path, a, fixture_bytes, "application/offset+octet-stream",
        {"Tus-Resumable": "1.0.0", "Upload-Offset": "0", "Upload-Checksum": "sha1 " + fixture_checksum})
    expect(204, code, "upload TUS " + fixture_type + " fixture bytes")
    fixture_finalize_path = (
        "/api/v1/patients/" + patient_a + "/medical-file-uploads/" +
        fixture_upload_id + "/finalize")
    code, fixture_record = call(
        "POST", fixture_finalize_path, a, {"operationId": fixture_operation})
    expect(201, code, "finalize TUS " + fixture_type + " fixture")
    code, fixture_retry = call(
        "POST", fixture_finalize_path, a, {"operationId": fixture_operation})
    expect(200, code, "idempotent finalization for " + fixture_type + " fixture")
    assert fixture_retry["id"] == fixture_record["id"] and fixture_retry["repeated"] is True
    code, downloaded_fixture, _ = call_bytes(
        "GET", medical_path_a + "/" + fixture_record["id"], a)
    expect(200, code, "download TUS " + fixture_type + " fixture")
    assert downloaded_fixture == fixture_bytes
    expect(404, call_bytes(
        "GET", medical_path_a + "/" + fixture_record["id"], b)[0],
        "other clinic cannot download TUS " + fixture_type + " fixture")
    format_records.append({
        "fileId": fixture_record["id"],
        "fileName": fixture_name,
        "payload": base64.b64encode(fixture_bytes).decode("ascii"),
        "sha256": hashlib.sha256(fixture_bytes).hexdigest(),
    })

if restore_manifest_path:
    restore_manifest = Path(restore_manifest_path)
    manifest_data = json.loads(restore_manifest.read_text(encoding="utf-8"))
    manifest_data["formatFiles"] = format_records
    restore_manifest.write_text(json.dumps(manifest_data), encoding="utf-8")
    if os.name == "posix":
        restore_manifest.chmod(0o600)

# The server must reject missing/malformed expected hashes before accepting
# a resumable resource, and reject valid-but-wrong hashes before object storage.
invalid_sha_values = dict(tus_values)
invalid_sha_values.update({
    "operationId": str(uuid.uuid4()),
    "filename": "invalid-sha-synthetic.png",
    "sha256": "not-a-sha256",
})
invalid_sha_headers = {
    "Tus-Resumable": "1.0.0",
    "Upload-Length": str(len(synthetic_png_bytes)),
    "Upload-Metadata": tus_metadata(invalid_sha_values),
}
expect(400, call_bytes("POST", tus_base, a, extra_headers=invalid_sha_headers)[0],
       "tus rejects malformed expected SHA-256 metadata")

hash_mismatch_operation = str(uuid.uuid4())
hash_mismatch_values = dict(tus_values)
hash_mismatch_values.update({
    "operationId": hash_mismatch_operation,
    "filename": "sha-mismatch-synthetic.png",
    "sha256": "0" * 64,
})
hash_mismatch_headers = {
    "Tus-Resumable": "1.0.0",
    "Upload-Length": str(len(synthetic_png_bytes)),
    "Upload-Metadata": tus_metadata(hash_mismatch_values),
}
code, _, hash_mismatch_response_headers = call_bytes(
    "POST", tus_base, a, extra_headers=hash_mismatch_headers)
expect(201, code, "tus creates a valid-format but wrong-hash fixture")
hash_mismatch_location = next(
    (value for key, value in hash_mismatch_response_headers.items() if key.lower() == "location"), None)
assert hash_mismatch_location, hash_mismatch_response_headers
hash_mismatch_path = urllib.parse.urlparse(hash_mismatch_location).path if "://" in hash_mismatch_location else hash_mismatch_location
if not hash_mismatch_path.startswith("/"):
    hash_mismatch_path = "/" + hash_mismatch_path
hash_mismatch_upload_id = hash_mismatch_path.rstrip("/").split("/")[-1]
hash_mismatch_checksum = base64.b64encode(hashlib.sha1(synthetic_png_bytes).digest()).decode("ascii")
code, _, _ = call_bytes(
    "PATCH", hash_mismatch_path, a, synthetic_png_bytes, "application/offset+octet-stream",
    {"Tus-Resumable": "1.0.0", "Upload-Offset": "0", "Upload-Checksum": "sha1 " + hash_mismatch_checksum})
expect(204, code, "tus stores the hash-mismatch fixture in private staging")
hash_mismatch_finalize = (
    "/api/v1/patients/" + patient_a + "/medical-file-uploads/" +
    hash_mismatch_upload_id + "/finalize")
code, hash_mismatch_result = call(
    "POST", hash_mismatch_finalize, a, {"operationId": hash_mismatch_operation})
expect(422, code, "tus rejects a payload that differs from its declared SHA-256")
assert hash_mismatch_result["error"] == "medical_upload_sha256_mismatch"
expect(404, call_bytes(
    "HEAD", hash_mismatch_path, a, extra_headers={"Tus-Resumable": "1.0.0"})[0],
    "hash-mismatched TUS staging is deleted")
code, hash_mismatch_list = call("GET", medical_path_a, a)
expect(200, code, "read medical metadata after hash-mismatch rejection")
assert all(item["originalFileName"] != "sha-mismatch-synthetic.png" for item in hash_mismatch_list)

# A padded synthetic PNG-signature payload forces three chunks at the
# production client's 1 MiB chunk size without using patient data.
tus_headers = {
    "Tus-Resumable": "1.0.0",
    "Upload-Length": str(len(tus_payload)),
    "Upload-Metadata": tus_metadata(tus_values),
}
oversize_values = dict(tus_values)
oversize_values.update({
    "operationId": str(uuid.uuid4()),
    "filename": "oversize-synthetic.png",
})
oversize_headers = dict(tus_headers)
oversize_headers["Upload-Length"] = str(64 * 1024 * 1024 + 1)
oversize_headers["Upload-Metadata"] = tus_metadata(oversize_values)
expect(413, call_bytes("POST", tus_base, a, extra_headers=oversize_headers)[0],
       "tus rejects files larger than the 64 MiB contract")

code, _, tus_response_headers = call_bytes("POST", tus_base, a, extra_headers=tus_headers)
expect(201, code, "tus creates an authenticated resumable medical upload")
location = next((value for key, value in tus_response_headers.items() if key.lower() == "location"), None)
assert location, tus_response_headers
tus_upload_path = urllib.parse.urlparse(location).path if "://" in location else location
if not tus_upload_path.startswith("/"):
    tus_upload_path = "/" + tus_upload_path
tus_upload_id = tus_upload_path.rstrip("/").split("/")[-1]
tus_chunk_size = 1024 * 1024
tus_first = tus_payload[:tus_chunk_size]
tus_second = tus_payload[tus_chunk_size:2 * tus_chunk_size]
tus_third = tus_payload[2 * tus_chunk_size:]

def tus_patch(offset, chunk, checksum_override=None):
    checksum = checksum_override or base64.b64encode(hashlib.sha1(chunk).digest()).decode("ascii")
    return call_bytes("PATCH", tus_upload_path, a, chunk, "application/offset+octet-stream", {
        "Tus-Resumable": "1.0.0",
        "Upload-Offset": str(offset),
        "Upload-Checksum": "sha1 " + checksum,
    })

wrong_checksum = base64.b64encode(hashlib.sha1(tus_second).digest()).decode("ascii")
code, _, _ = tus_patch(0, tus_first, wrong_checksum)
expect(460, code, "tus rejects a chunk with an incorrect SHA-1 checksum")
code, _, tus_head = call_bytes("HEAD", tus_upload_path, a, extra_headers={"Tus-Resumable": "1.0.0"})
expect(200, code, "tus HEAD confirms a rejected checksum did not advance the offset")
assert int(tus_head["Upload-Offset"]) == 0

code, _, _ = tus_patch(0, tus_first)
expect(204, code, "tus accepts first checksummed chunk")
restart_api_process()
code, _, tus_head = call_bytes("HEAD", tus_upload_path, a, extra_headers={"Tus-Resumable": "1.0.0"})
expect(200, code, "tus HEAD recovers the persisted offset after API process restart")
assert int(tus_head["Upload-Offset"]) == len(tus_first)
assert "no-store" in tus_head.get("Cache-Control", "").lower()

code, _, _ = tus_patch(0, tus_first)
expect(409, code, "tus rejects a stale Upload-Offset without changing stored bytes")
code, _, tus_head = call_bytes("HEAD", tus_upload_path, a, extra_headers={"Tus-Resumable": "1.0.0"})
expect(200, code, "tus HEAD confirms stale offset rejection preserved the current offset")
assert int(tus_head["Upload-Offset"]) == len(tus_first)

code, _, _ = call_bytes(
    "PATCH", tus_upload_path, a, tus_second, "application/octet-stream",
    {"Tus-Resumable": "1.0.0", "Upload-Offset": str(len(tus_first))})
expect(415, code, "tus requires application/offset+octet-stream for PATCH")
expect(404, call_bytes("HEAD", tus_upload_path, b, extra_headers={"Tus-Resumable": "1.0.0"})[0],
       "another clinic cannot inspect a resumable upload")
code, _, _ = tus_patch(len(tus_first), tus_second)
expect(204, code, "tus resumes with the second 1 MiB chunk")
code, _, tus_head = call_bytes("HEAD", tus_upload_path, a, extra_headers={"Tus-Resumable": "1.0.0"})
expect(200, code, "tus reports the second persisted chunk offset")
assert int(tus_head["Upload-Offset"]) == len(tus_first) + len(tus_second)
code, _, _ = tus_patch(len(tus_first) + len(tus_second), tus_third)
expect(204, code, "tus accepts the final partial chunk")
code, _, tus_head = call_bytes("HEAD", tus_upload_path, a, extra_headers={"Tus-Resumable": "1.0.0"})
expect(200, code, "tus reports the completed multi-chunk byte offset")
assert int(tus_head["Upload-Offset"]) == len(tus_payload)

finalize_path = "/api/v1/patients/" + patient_a + "/medical-file-uploads/" + tus_upload_id + "/finalize"
code, tus_record = call("POST", finalize_path, a, {"operationId": tus_operation})
expect(201, code, "completed tus upload is scanned and promoted to SeaweedFS")
assert tus_record["sha256Hex"] == hashlib.sha256(tus_payload).hexdigest()
if restore_manifest_path:
    restore_manifest = Path(restore_manifest_path)
    manifest_data = json.loads(restore_manifest.read_text(encoding="utf-8"))
    manifest_data.update({
        "tusFileId": tus_record["id"],
        "tusPayload": base64.b64encode(tus_payload).decode("ascii"),
        "tusSha256": hashlib.sha256(tus_payload).hexdigest(),
    })
    restore_manifest.write_text(json.dumps(manifest_data), encoding="utf-8")
    if os.name == "posix":
        restore_manifest.chmod(0o600)
code, tus_retry = call("POST", finalize_path, a, {"operationId": tus_operation})
expect(200, code, "tus finalization is idempotent after staging cleanup")
assert tus_retry["id"] == tus_record["id"] and tus_retry["repeated"] is True
code, tus_bytes, _ = call_bytes("GET", medical_path_a + "/" + tus_record["id"], a)
expect(200, code, "clinic A downloads the finalized resumable medical file")
assert tus_bytes == tus_payload
expect(404, call_bytes("GET", medical_path_a + "/" + tus_record["id"], b)[0],
       "clinic B cannot download a finalized clinic A tus file")

# Race two finalization requests for one completed upload. At most one metadata
# row/object may become visible; a retry after either response must return it.
concurrent_operation = str(uuid.uuid4())
concurrent_values = dict(tus_values)
concurrent_values.update({
    "operationId": concurrent_operation,
    "filename": "concurrent-finalize-synthetic.png",
    "sha256": hashlib.sha256(synthetic_png_bytes).hexdigest(),
})
concurrent_headers = {
    "Tus-Resumable": "1.0.0",
    "Upload-Length": str(len(synthetic_png_bytes)),
    "Upload-Metadata": tus_metadata(concurrent_values),
}
code, _, concurrent_headers_out = call_bytes(
    "POST", tus_base, a, extra_headers=concurrent_headers)
expect(201, code, "tus creates concurrent-finalization fixture")
concurrent_location = next(
    (value for key, value in concurrent_headers_out.items() if key.lower() == "location"), None)
assert concurrent_location, concurrent_headers_out
concurrent_path = urllib.parse.urlparse(concurrent_location).path if "://" in concurrent_location else concurrent_location
if not concurrent_path.startswith("/"):
    concurrent_path = "/" + concurrent_path
concurrent_upload_id = concurrent_path.rstrip("/").split("/")[-1]
concurrent_checksum = base64.b64encode(hashlib.sha1(synthetic_png_bytes).digest()).decode("ascii")
code, _, _ = call_bytes(
    "PATCH", concurrent_path, a, synthetic_png_bytes, "application/offset+octet-stream",
    {"Tus-Resumable": "1.0.0", "Upload-Offset": "0", "Upload-Checksum": "sha1 " + concurrent_checksum})
expect(204, code, "tus stores concurrent-finalization fixture")
concurrent_finalize_path = (
    "/api/v1/patients/" + patient_a + "/medical-file-uploads/" +
    concurrent_upload_id + "/finalize")
def finalize_concurrently(_):
    return call("POST", concurrent_finalize_path, a, {"operationId": concurrent_operation})
with ThreadPoolExecutor(max_workers=2) as pool:
    concurrent_results = list(pool.map(finalize_concurrently, range(2)))
concurrent_statuses = sorted(result[0] for result in concurrent_results)
assert concurrent_statuses == [200, 201], (
    "Concurrent finalization must converge to one created record and one idempotent replay: " +
    repr(concurrent_statuses))
code, concurrent_retry = call(
    "POST", concurrent_finalize_path, a, {"operationId": concurrent_operation})
expect(200, code, "concurrent TUS finalization converges on the existing record")
assert concurrent_retry["repeated"] is True
concurrent_list_code, concurrent_list = call("GET", medical_path_a, a)
expect(200, concurrent_list_code, "read metadata after concurrent TUS finalization")
assert sum(1 for item in concurrent_list
           if item["originalFileName"] == "concurrent-finalize-synthetic.png") == 1
code, concurrent_bytes, _ = call_bytes(
    "GET", medical_path_a + "/" + concurrent_retry["id"], a)
expect(200, code, "download single concurrent-finalization result")
assert concurrent_bytes == synthetic_png_bytes

# The TUS metadata filename is untrusted too: reject a PNG payload named .exe.
tus_mismatch_operation = str(uuid.uuid4())
tus_mismatch_values = dict(tus_values)
tus_mismatch_values.update({
    "operationId": tus_mismatch_operation,
    "filename": "resumable-synthetic.exe",
    "sha256": hashlib.sha256(synthetic_png_bytes).hexdigest(),
})
tus_mismatch_headers = dict(tus_headers)
tus_mismatch_headers["Upload-Length"] = str(len(synthetic_png_bytes))
tus_mismatch_headers["Upload-Metadata"] = tus_metadata(tus_mismatch_values)
code, _, tus_mismatch_response_headers = call_bytes(
    "POST", tus_base, a, extra_headers=tus_mismatch_headers)
expect(201, code, "tus creates an upload for server-side filename validation")
mismatch_location = next(
    (value for key, value in tus_mismatch_response_headers.items() if key.lower() == "location"), None)
assert mismatch_location, tus_mismatch_response_headers
tus_mismatch_path = urllib.parse.urlparse(mismatch_location).path if "://" in mismatch_location else mismatch_location
if not tus_mismatch_path.startswith("/"):
    tus_mismatch_path = "/" + tus_mismatch_path
mismatch_checksum = base64.b64encode(hashlib.sha1(synthetic_png_bytes).digest()).decode("ascii")
code, _, _ = call_bytes(
    "PATCH", tus_mismatch_path, a, synthetic_png_bytes, "application/offset+octet-stream",
    {"Tus-Resumable": "1.0.0", "Upload-Offset": "0", "Upload-Checksum": "sha1 " + mismatch_checksum})
expect(204, code, "tus accepts bytes before final signature/filename validation")
mismatch_upload_id = tus_mismatch_path.rstrip("/").split("/")[-1]
mismatch_finalize = (
    "/api/v1/patients/" + patient_a + "/medical-file-uploads/" +
    mismatch_upload_id + "/finalize")
expect(415, call("POST", mismatch_finalize, a, {"operationId": tus_mismatch_operation})[0],
       "tus finalization rejects a filename extension that conflicts with the detected signature")
code, medical_after_mismatch = call("GET", medical_path_a, a)
expect(200, code, "clinic A can still list valid files after a rejected TUS finalization")
assert all(item["originalFileName"] != "resumable-synthetic.exe" for item in medical_after_mismatch)

# Incomplete uploads are not promoted to the MedicalFiles table and can be terminated.
incomplete_operation = str(uuid.uuid4())
incomplete_values = dict(tus_values)
incomplete_values.update({
    "operationId": incomplete_operation,
    "filename": "incomplete-synthetic.png",
    "sha256": hashlib.sha256(synthetic_png_bytes).hexdigest(),
})
code, _, incomplete_headers = call_bytes("POST", tus_base, a, extra_headers={
    "Tus-Resumable": "1.0.0",
    "Upload-Length": str(len(synthetic_png_bytes)),
    "Upload-Metadata": tus_metadata(incomplete_values),
})
expect(201, code, "tus creates a second incomplete upload")
incomplete_location = next((value for key, value in incomplete_headers.items() if key.lower() == "location"), None)
incomplete_path = urllib.parse.urlparse(incomplete_location).path if "://" in incomplete_location else incomplete_location
if not incomplete_path.startswith("/"):
    incomplete_path = "/" + incomplete_path
incomplete_first = synthetic_png_bytes[:max(1, len(synthetic_png_bytes) // 2)]
code, _, _ = call_bytes("PATCH", incomplete_path, a, incomplete_first, "application/offset+octet-stream", {
    "Tus-Resumable": "1.0.0", "Upload-Offset": "0",
})
expect(204, code, "tus persists an incomplete upload chunk")
incomplete_upload_id = incomplete_path.rstrip("/").split("/")[-1]
incomplete_finalize = "/api/v1/patients/" + patient_a + "/medical-file-uploads/" + incomplete_upload_id + "/finalize"
expect(409, call("POST", incomplete_finalize, a, {"operationId": incomplete_operation})[0],
       "tus refuses to finalize an upload before all bytes arrive")
code, medical_after_partial = call("GET", medical_path_a, a)
expect(200, code, "medical-file listing remains available during a partial upload")
assert all(item["originalFileName"] != "incomplete-synthetic.png" for item in medical_after_partial)
code, _, _ = call_bytes("DELETE", incomplete_path, a, extra_headers={"Tus-Resumable": "1.0.0"})
expect(204, code, "tus termination removes an abandoned partial upload")

# The antivirus gate also runs for tus finalization, not only direct POST uploads.
tus_eicar_operation = str(uuid.uuid4())
tus_eicar_values = dict(tus_values)
tus_eicar_values.update({
    "operationId": tus_eicar_operation,
    "filename": "synthetic-eicar-tus.png",
    "sha256": hashlib.sha256(eicar_test_bytes).hexdigest(),
})
code, _, eicar_headers = call_bytes("POST", tus_base, a, extra_headers={
    "Tus-Resumable": "1.0.0",
    "Upload-Length": str(len(eicar_test_bytes)),
    "Upload-Metadata": tus_metadata(tus_eicar_values),
})
expect(201, code, "tus creates the harmless EICAR antivirus fixture")
eicar_location = next((value for key, value in eicar_headers.items() if key.lower() == "location"), None)
eicar_path = urllib.parse.urlparse(eicar_location).path if "://" in eicar_location else eicar_location
if not eicar_path.startswith("/"):
    eicar_path = "/" + eicar_path
code, _, _ = call_bytes("PATCH", eicar_path, a, eicar_test_bytes, "application/offset+octet-stream", {
    "Tus-Resumable": "1.0.0", "Upload-Offset": "0",
})
expect(204, code, "tus accepts EICAR bytes into private staging only")
eicar_upload_id = eicar_path.rstrip("/").split("/")[-1]
eicar_finalize = "/api/v1/patients/" + patient_a + "/medical-file-uploads/" + eicar_upload_id + "/finalize"
code, _, _ = call("POST", eicar_finalize, a, {"operationId": tus_eicar_operation})
expect(422, code, "ClamAV rejects EICAR before a tus file reaches SeaweedFS")

medical_path_b = "/api/v1/patients/" + patient_b + "/medical-files"
code, own_b_body, _ = call_bytes("POST", medical_path_b, b, synthetic_png_bytes, "image/png", {
    "X-Operation-Id": str(uuid.uuid4()), "X-File-Name": "clinic-b-synthetic.png"
})
expect(201, code, "clinic B can upload only to its own patient")
clinic_b_record = json.loads(own_b_body)
if restore_manifest_path:
    restore_manifest = Path(restore_manifest_path)
    manifest_data = json.loads(restore_manifest.read_text(encoding="utf-8"))
    manifest_data.update({
        "clinicBPatientId": patient_b,
        "clinicBFileId": clinic_b_record["id"],
    })
    restore_manifest.write_text(json.dumps(manifest_data), encoding="utf-8")
    if os.name == "posix":
        restore_manifest.chmod(0o600)
code, medical_list_b = call("GET", medical_path_b, b)
expect(200, code, "clinic B lists its own medical file")
assert len(medical_list_b) == 1
code, medical_audit = call("GET", "/api/v1/audit/events?limit=100", a)
expect(200, code, "clinic A can audit medical file access")
assert any(e["action"] == "medical_file.created" and e["subjectId"] == medical_file_id for e in medical_audit)
assert any(e["action"] == "medical_file.read" and e["subjectId"] == medical_file_id for e in medical_audit)
assert all("objectKey" not in event and "storageKey" not in event for event in medical_audit)

# Clinical safety alerts: allergies/medications must be visible only to clinical users.
alerts_path = "/api/v1/patients/" + patient_a + "/medical-alerts"
new_alert = {
    "operationId": str(uuid.uuid4()),
    "category": "allergy", "name": "FAKE PENICILLIN ALLERGY",
    "details": "SYNTHETIC TEST - NEVER REAL HEALTH DATA",
    "severity": "severe",
}
status, alert = call("POST", alerts_path, a, new_alert)
expect(201, status, "create synthetic allergy alert")
alert_id = alert["id"]
expect(200, call("POST", alerts_path, a, new_alert)[0], "allergy alert idempotent retry")
expect(409, call("POST", alerts_path, a,
    dict(new_alert, severity="mild"))[0], "allergy retry rejects changed severity")
expect(409, call("POST", alerts_path, a,
    dict(new_alert, name="FAKE DIFFERENT ALLERGY"))[0],
    "allergy retry rejects changed clinical name")
code, alerts = call("GET", alerts_path, a)
expect(200, code, "doctor reads synthetic medical alerts")
assert any(row["id"] == alert_id and row["status"] == "active" for row in alerts)
expect(404, call("GET", alerts_path, b)[0], "cross-clinic allergy read prohibited")
expect(404, call("POST", alerts_path, b, {
    "operationId": str(uuid.uuid4()), "category": "allergy",
    "name": "CANNOT WRITE", "severity": "severe"
})[0], "cross-clinic allergy creation prohibited")
expect(400, call("POST", alerts_path, a, {
    "operationId": str(uuid.uuid4()), "category": "random",
    "name": "INVALID", "severity": "severe"
})[0], "unexpected alert category rejected")
expect(200, call("PUT", "/api/v1/medical-alerts/" + alert_id + "/status", a, {
    "status": "resolved", "version": 1
})[0], "clinician resolves synthetic alert")
expect(409, call("PUT", "/api/v1/medical-alerts/" + alert_id + "/status", a, {
    "status": "active", "version": 1
})[0], "stale clinical alert update rejected")
expect(404, call("PUT", "/api/v1/medical-alerts/" + alert_id + "/status", b, {
    "status": "active", "version": 2
})[0], "other clinic cannot modify medical alerts")

# Dental chart and treatment-plan integration (inspired by open dental EHR workflows).
finding = {
    "operationId": str(uuid.uuid4()), "toothFdi": 36,
    "surface": "all", "condition": "caries", "note": "SYNTHETIC FINDING"
}
finding_path = "/api/v1/patients/" + patient_a + "/tooth-findings"
expect(201, call("POST", finding_path, a, finding)[0], "append tooth finding")
expect(200, call("POST", finding_path, a, finding)[0], "tooth finding idempotent retry")
expect(409, call("POST", finding_path, a,
    dict(finding, condition="restoration"))[0],
    "tooth finding retry rejects changed diagnosis")
expect(409, call("POST", finding_path, a,
    dict(finding, note="DIFFERENT SYNTHETIC FINDING"))[0],
    "tooth finding retry rejects changed note")
expect(200, call("GET", finding_path, a)[0], "read tooth findings")
expect(404, call("GET", finding_path, b)[0], "other clinic tooth chart denied")
expect(404, call("POST", finding_path, b, {
    "operationId": str(uuid.uuid4()), "toothFdi": 36,
    "surface": "all", "condition": "caries", "note": "NOT ALLOWED"
})[0], "other clinic cannot write patient tooth chart")
expect(400, call("POST", finding_path, a, {
    "operationId": str(uuid.uuid4()), "toothFdi": 99,
    "surface": "all", "condition": "caries", "note": "INVALID"
})[0], "invalid FDI tooth rejected")
plan_path = "/api/v1/patients/" + patient_a + "/treatment-plan"
plan_input = {
    "operationId": str(uuid.uuid4()), "toothFdi": 36,
    "procedureName": "FAKE RESTORATION", "feeMru": 450
}
code, plan = call("POST", plan_path, a, plan_input)
expect(201, code, "add treatment plan item")
expect(200, call("POST", plan_path, a, plan_input)[0], "treatment plan retry idempotent")
expect(409, call("POST", plan_path, a,
    dict(plan_input, feeMru=900))[0],
    "treatment plan retry rejects changed fee")
expect(409, call("POST", plan_path, a,
    dict(plan_input, procedureName="FAKE DIFFERENT PROCEDURE"))[0],
    "treatment plan retry rejects changed procedure")
expect(200, call("GET", plan_path, a)[0], "list treatment plan")
expect(404, call("GET", plan_path, b)[0], "plan isolated from another clinic")
expect(404, call("POST", plan_path, b, {
    "operationId": str(uuid.uuid4()), "toothFdi": 36,
    "procedureName": "FORBIDDEN", "feeMru": 50
})[0], "other clinic cannot create plan item")
plan_id = plan["id"]
expect(200, call("PUT", "/api/v1/treatment-plan/" + plan_id + "/status", a, {
    "status": "accepted", "version": 1
})[0], "doctor changes treatment status")
expect(409, call("PUT", "/api/v1/treatment-plan/" + plan_id + "/status", a, {
    "status": "completed", "version": 1
})[0], "stale treatment update rejected")
expect(404, call("PUT", "/api/v1/treatment-plan/" + plan_id + "/status", b, {
    "status": "completed", "version": 2
})[0], "cross-clinic treatment update denied")


# OpenDentist-informed laboratory workflow: original .NET implementation.
lab_path = "/api/v1/patients/" + patient_a + "/lab-cases"
lab_order = {
    "operationId": str(uuid.uuid4()),
    "labName": "FAKE DENTAL LAB",
    "caseType": "Synthetic crown",
    "toothFdi": 36,
    "shade": "A2",
    "feeMru": 320,
    "dueAt": None,
    "note": "SYNTHETIC ONLY",
}
status, lab = call("POST", lab_path, a, lab_order)
expect(201, status, "clinic A creates synthetic laboratory order")
lab_id = lab["id"]
expect(200, call("POST", lab_path, a, lab_order)[0],
       "laboratory retry with same operation ID is idempotent")
expect(409, call("POST", lab_path, a, dict(lab_order, shade="A3"))[0],
       "laboratory retry with changed payload rejected")
expect(400, call("POST", lab_path, a, dict(lab_order,
       operationId=str(uuid.uuid4()), toothFdi=99))[0],
       "invalid laboratory FDI number rejected")
expect(404, call("POST", lab_path, b, dict(lab_order,
       operationId=str(uuid.uuid4())))[0],
       "other clinic cannot create laboratory order for clinic A patient")
expect(404, call("GET", lab_path, b)[0],
       "other clinic cannot list patient laboratory history")
expect(200, call("GET", lab_path, a)[0],
       "clinic A can read its patient laboratory history")
code, case_list = call("GET", "/api/v1/lab-cases", a)
expect(200, code, "clinic A lists its laboratory orders")
assert any(row["id"] == lab_id for row in case_list)
code, other_cases = call("GET", "/api/v1/lab-cases", b)
expect(200, code, "clinic B lists only its laboratory orders")
assert all(row["id"] != lab_id for row in other_cases)
expect(400, call("GET", "/api/v1/lab-cases?status=invalid", a)[0],
       "invalid laboratory status filter rejected")
status_path = "/api/v1/lab-cases/" + lab_id + "/status"
expect(404, call("PUT", status_path, b, {"status": "received", "version": 1})[0],
       "other clinic cannot change laboratory status")
expect(409, call("PUT", status_path, a, {"status": "seated", "version": 1})[0],
       "laboratory case cannot skip receiving")
expect(200, call("PUT", status_path, a, {"status": "in_lab", "version": 1})[0],
       "laboratory case moves to in_lab")
expect(409, call("PUT", status_path, a, {"status": "received", "version": 1})[0],
       "stale laboratory version rejected")
expect(200, call("PUT", status_path, a, {"status": "received", "version": 2})[0],
       "laboratory case received")
expect(200, call("PUT", status_path, a, {"status": "seated", "version": 3})[0],
       "laboratory case seated")
expect(409, call("PUT", status_path, a, {"status": "cancelled", "version": 4})[0],
       "completed laboratory case cannot be cancelled")


appt = {
    "operationId": str(uuid.uuid4()),
    "patientId": patient_a, "startsAt": "2026-12-01T09:00:00Z",
    "endsAt": "2026-12-01T09:30:00Z", "reason": "Synthetic appointment"
}
expect(201, call("POST", "/api/v1/appointments", a, appt)[0], "create appointment")
expect(200, call("POST", "/api/v1/appointments", a, appt)[0], "appointment idempotent retry")
expect(409, call("POST", "/api/v1/appointments", a,
    dict(appt, reason="Conflicting reason"))[0], "reject conflicting appointment retry")
expect(200, call("GET", "/api/v1/appointments", a)[0], "list appointments")
scheduled = call("GET", "/api/v1/appointments", a)[1][0]
assert scheduled["status"] == "scheduled"

expect(409, call("POST", "/api/v1/appointments", a, {
    **appt, "operationId": str(uuid.uuid4()),
    "startsAt": "2026-12-01T09:15:00Z",
    "endsAt": "2026-12-01T09:45:00Z"
})[0], "same patient cannot have overlapping appointment")
expect(201, call("POST", "/api/v1/appointments", a, {
    **appt, "operationId": str(uuid.uuid4()),
    "startsAt": "2026-12-01T09:30:00Z",
    "endsAt": "2026-12-01T10:00:00Z"
})[0], "adjacent patient appointments are allowed")
expect(201, call("POST", "/api/v1/appointments", a, {
    **appt, "operationId": str(uuid.uuid4()),
    "startsAt": "2026-12-01T10:00:00Z",
    "endsAt": "2026-12-01T10:30:00Z"
})[0], "later appointment permitted")
# Two devices attempt to book the same patient and time simultaneously.
concurrent_start = "2026-12-02T10:00:00Z"
concurrent_end = "2026-12-02T10:30:00Z"
def book_parallel(_):
    data = dict(appt,
        operationId=str(uuid.uuid4()),
        startsAt=concurrent_start,
        endsAt=concurrent_end,
        reason="Simultaneous synthetic booking")
    return call("POST", "/api/v1/appointments", a, data)[0]
with ThreadPoolExecutor(max_workers=2) as pool:
    results = list(pool.map(book_parallel, range(2)))
assert sorted(results) == [201, 409], (
    "Simultaneous bookings for one patient must not both succeed: " + repr(results))
active = [
    event for event in call("GET", "/api/v1/appointments", a)[1]
    if event["patientId"] == patient_a and
       event["startsAt"].startswith("2026-12-02T10:00:00") and
       event["status"] == "scheduled"
]
assert len(active) == 1, "Exactly one concurrent appointment must persist"
print("PASS: simultaneous patient booking conflict resolved")

expect(404, call("POST", "/api/v1/appointments/" + scheduled["id"] + "/cancel", b)[0],
       "other clinic cannot cancel appointment")
expect(200, call("POST", "/api/v1/appointments/" + scheduled["id"] + "/cancel", a)[0],
       "owner cancels synthetic appointment")
expect(200, call("POST", "/api/v1/appointments/" + scheduled["id"] + "/cancel", a)[0],
       "appointment cancellation is idempotent")
expect(201, call("POST", "/api/v1/appointments", a, {
    **appt, "operationId": str(uuid.uuid4())
})[0], "cancelled slot can be rebooked")

# DentalERP-inspired patient arrival / departure transitions (synthetic only).
arrival_input = {
    **appt, "operationId": str(uuid.uuid4()),
    "startsAt": "2026-12-12T09:00:00Z",
    "endsAt": "2026-12-12T09:30:00Z",
    "reason": "SYNTHETIC ARRIVAL WORKFLOW"
}
code, arrival = call("POST", "/api/v1/appointments", a, arrival_input)
expect(201, code, "create synthetic arrival appointment")
arrival_url = "/api/v1/appointments/" + arrival["id"]
expect(404, call("POST", arrival_url + "/check-in", b)[0],
       "other clinic cannot check in own clinic's patient")
expect(409, call("POST", arrival_url + "/check-out", a)[0],
       "checkout requires patient arrival")
expect(200, call("POST", arrival_url + "/check-in", a)[0],
       "patient checked in")
code, repeated_arrival = call("POST", arrival_url + "/check-in", a)
expect(200, code, "repeat check-in idempotent")
assert repeated_arrival["repeated"] is True
expect(409, call("POST", arrival_url + "/cancel", a)[0],
       "checked-in appointment cannot be cancelled")
expect(409, call("POST", "/api/v1/appointments", a, {
    **arrival_input, "operationId": str(uuid.uuid4()),
    "startsAt": "2026-12-12T09:15:00Z",
    "endsAt": "2026-12-12T09:45:00Z"
})[0], "checked-in patient still blocks overlapping booking")
expect(200, call("POST", arrival_url + "/check-out", a)[0],
       "clinician completes appointment")
code, repeated_checkout = call("POST", arrival_url + "/check-out", a)
expect(200, code, "repeat checkout idempotent")
assert repeated_checkout["repeated"] is True
expect(409, call("POST", arrival_url + "/cancel", a)[0],
       "completed appointment cannot be cancelled")
expect(404, call("POST", arrival_url + "/check-out", b)[0],
       "other clinic cannot complete appointment")

invoice_draft = {
    "operationId": str(uuid.uuid4()),
    "patientId": patient_a, "totalMru": 200, "description": "Synthetic treatment"
}
expect(201, call("POST", "/api/v1/invoices", a, invoice_draft)[0], "create invoice")
expect(200, call("POST", "/api/v1/invoices", a, invoice_draft)[0], "invoice idempotent retry")
expect(409, call("POST", "/api/v1/invoices", a,
    dict(invoice_draft, totalMru=400))[0], "reject conflicting invoice retry")
invoice = call("GET", "/api/v1/invoices", a)[1][0]["id"]
payment = {
    "invoiceId": invoice, "operationId": str(uuid.uuid4()),
    "amountMru": 50, "method": "cash",
}
expect(201, call("POST", "/api/v1/payments", a, payment)[0], "create payment")
expect(200, call("POST", "/api/v1/payments", a, payment)[0], "payment idempotent retry")
expect(409, call("POST", "/api/v1/payments", a, dict(payment, amountMru=175))[0],
       "reject conflicting payment retry")
expect(409, call("POST", "/api/v1/payments", a, {
    "invoiceId": invoice, "operationId": str(uuid.uuid4()), "amountMru": 200, "method": "cash",
})[0], "reject payment exceeding outstanding amount")
code, invoice_detail = call("GET", "/api/v1/invoices/" + invoice, a)
expect(200, code, "billing details available to own clinic")
assert invoice_detail["totalMru"] == 200
assert invoice_detail["paidMru"] == 50
assert invoice_detail["balanceMru"] == 150
assert len(invoice_detail["payments"]) == 1
expect(404, call("GET", "/api/v1/invoices/" + invoice, b)[0],
       "other clinic cannot view invoice payments")
expect(409, call("PUT", "/api/v1/patients/" + patient_a, a, {
    "version": 999, "name": "Stale", "phone": "",
})[0], "reject stale patient revision")

# Staff provisioning: one owner + four staff accounts maximum per clinic.
roles = ["dentist", "assistant", "reception", "accountant"]
for index, role in enumerate(roles):
    expect(201, call("POST", "/api/v1/staff", a, {
        "name": "Synthetic User " + str(index),
        "email": "staff-" + str(index) + "@example.invalid",
        "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
        "role": role,
    })[0], "create permitted staff role " + role)
expect(409, call("POST", "/api/v1/staff", a, {
    "name": "Sixth Account",
    "email": "sixth@example.invalid",
    "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
    "role": "assistant",
})[0], "reject sixth active clinic account")
assert len(call("GET", "/api/v1/staff", a)[1]) == 5

# Scheduling resources: enforce dentist + dental-chair availability per clinic.
code, chair_a = call("POST", "/api/v1/scheduling/chairs", a,
                     {"name": "Synthetic Chair A"})
expect(201, code, "owner creates dental chair in own clinic")
code, chair_a2 = call("POST", "/api/v1/scheduling/chairs", a,
                      {"name": "Synthetic Chair A2"})
expect(201, code, "owner creates second dental chair")
expect(409, call("POST", "/api/v1/scheduling/chairs", a,
                 {"name": "Synthetic Chair A"})[0],
       "duplicate chair name rejected")
code, chair_b = call("POST", "/api/v1/scheduling/chairs", b,
                     {"name": "Synthetic Chair B"})
expect(201, code, "other clinic can create its own chair")
code, res_a = call("GET", "/api/v1/scheduling/resources", a)
expect(200, code, "clinic A reads booking resource directory")
code, res_b = call("GET", "/api/v1/scheduling/resources", b)
expect(200, code, "clinic B reads its own resource directory")
dentist_a = next(s["id"] for s in res_a["dentists"]
                 if s["name"] == "Synthetic User 0")
assert chair_a["id"] in {c["id"] for c in res_a["chairs"]}
assert chair_a["id"] not in {c["id"] for c in res_b["chairs"]}
assert dentist_a not in {s["id"] for s in res_b["dentists"]}

code, patient_c_result = call("POST", "/api/v1/patients", a, {
    "operationId": str(uuid.uuid4()), "name": "Synthetic Patient C", "phone": ""})
expect(201, code, "create second patient in clinic A for resource conflicts")
patient_c = patient_c_result["id"]
resource_booking = {
    "operationId": str(uuid.uuid4()), "patientId": patient_a,
    "startsAt": "2026-12-04T09:00:00Z", "endsAt": "2026-12-04T10:00:00Z",
    "reason": "Synthetic resource appointment",
    "dentistId": dentist_a, "chairId": chair_a["id"],
}
code, booked_resource = call("POST", "/api/v1/appointments", a, resource_booking)
expect(201, code, "book dentist and chair together")
expect(200, call("POST", "/api/v1/appointments", a, resource_booking)[0],
       "resource assignment identical retry")
expect(409, call("POST", "/api/v1/appointments", a,
                 dict(resource_booking, chairId=chair_a2["id"]))[0],
       "operation ID retry cannot switch dental chair")
expect(409, call("POST", "/api/v1/appointments", a, {
    **resource_booking, "operationId": str(uuid.uuid4()),
    "patientId": patient_c, "chairId": chair_a2["id"],
    "startsAt": "2026-12-04T09:30:00Z",
    "endsAt": "2026-12-04T10:00:00Z"})[0],
    "different patient cannot double-book dentist")
expect(409, call("POST", "/api/v1/appointments", a, {
    **resource_booking, "operationId": str(uuid.uuid4()),
    "patientId": patient_c, "dentistId": None,
    "startsAt": "2026-12-04T09:30:00Z",
    "endsAt": "2026-12-04T10:00:00Z"})[0],
    "different patient cannot double-book dental chair")
expect(400, call("POST", "/api/v1/appointments", b, {
    **resource_booking, "operationId": str(uuid.uuid4()),
    "patientId": patient_b, "startsAt": "2026-12-05T09:00:00Z",
    "endsAt": "2026-12-05T10:00:00Z"})[0],
    "clinic B cannot reserve clinic A dentist or chair")
expect(400, call("POST", "/api/v1/appointments", b, {
    **resource_booking, "operationId": str(uuid.uuid4()),
    "patientId": patient_b, "dentistId": None,
    "startsAt": "2026-12-05T09:00:00Z",
    "endsAt": "2026-12-05T10:00:00Z"})[0],
    "clinic B cannot use another clinic's chair")
expect(201, call("POST", "/api/v1/appointments", a, {
    **resource_booking, "operationId": str(uuid.uuid4()),
    "patientId": patient_c, "startsAt": "2026-12-04T10:00:00Z",
    "endsAt": "2026-12-04T10:30:00Z"})[0],
    "adjacent dentist and chair appointment allowed")
code, resource_events = call("GET", "/api/v1/appointments", a)
expect(200, code, "resource assignment present in clinic schedule")
assert any(e["id"] == booked_resource["id"] and
           e["dentistId"] == dentist_a and
           e["chairId"] == chair_a["id"] and
           e["chairName"] == "Synthetic Chair A" for e in resource_events)
expect(200, call("POST", "/api/v1/appointments/" +
                 booked_resource["id"] + "/cancel", a)[0],
       "cancel resource appointment frees dentist and chair")
expect(201, call("POST", "/api/v1/appointments", a, {
    **resource_booking, "operationId": str(uuid.uuid4()),
    "patientId": patient_c})[0],
    "released dentist and chair may be rebooked")

# Two different patients racing to reserve one chair must not both succeed.
def book_same_chair(patient_id):
    return call("POST", "/api/v1/appointments", a, {
        **resource_booking, "operationId": str(uuid.uuid4()),
        "patientId": patient_id, "dentistId": None,
        "startsAt": "2026-12-06T12:00:00Z",
        "endsAt": "2026-12-06T12:30:00Z"})[0]
with ThreadPoolExecutor(max_workers=2) as pool:
    statuses = list(pool.map(book_same_chair, [patient_a, patient_c]))
assert sorted(statuses) == [201, 409], (
    "Concurrent clinic chair reservations must not both succeed: " + repr(statuses))
print("PASS: parallel booking for a single chair is serialized")

accountant = login("staff-3@example.invalid")
expect(403, call("GET", images_a, accountant)[0],
       "accountant cannot list synthetic images")
expect(403, call("GET", images_a + "/" + image_id, accountant)[0],
       "accountant cannot view synthetic images")
expect(403, call("POST", images_a, accountant,
                 dict(image_input, operationId=str(uuid.uuid4())))[0],
       "accountant cannot upload synthetic images")
expect(403, call("POST", "/api/v1/scheduling/chairs", accountant,
                 {"name": "Unauthorized Chair"})[0],
       "accountant cannot provision dental chairs")
expect(403, call("GET", "/api/v1/patients", accountant)[0], "accountant cannot view patient list")
expect(403, call("GET", alerts_path, accountant)[0], "accountant cannot read medical alerts")
code, billing_options=call("GET", "/api/v1/billing/patient-options", accountant)
expect(200, code, "accountant can select billing patients without clinical notes")
assert all(set(p.keys()) == {"id", "name"} for p in billing_options)
assert any(row["id"] == patient_a for row in billing_options)
assert all(row["id"] != patient_b for row in billing_options)
expect(401, call("GET", "/api/v1/billing/patient-options", None)[0],
       "billing directory authentication required")
expect(403, call("POST", "/api/v1/staff", accountant, {
    "name": "Unauthorized", "email": "bad@example.invalid",
    "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"], "role": "assistant",
})[0], "non-owner cannot provision staff")
expect(200, call("GET", "/api/v1/invoices", accountant)[0], "accountant may view clinic invoices")

reception = login("staff-2@example.invalid")
expect(200, call("GET", "/api/v1/patients", reception)[0], "reception active session")
# Do not rely on staff ordering: use the login identity from a dedicated endpoint.
# GET /me returns the user's own ID.
reception_id = call("GET", "/api/v1/me", reception)[1]["id"]
expect(204, call("POST", "/api/v1/staff/" + reception_id + "/deactivate", a)[0],
       "owner deactivates reception")
expect(401, call("GET", "/api/v1/patients", reception)[0],
       "deactivated JWT immediately rejected")
expect(409, call("POST", "/api/v1/staff/" + call("GET","/api/v1/me",a)[1]["id"] + "/deactivate", a)[0],
       "owner cannot deactivate self")

# Clinic owner can review metadata of patient-record accesses, never clinical notes.
code, audit_a = call("GET", "/api/v1/audit/events?limit=100", a)
expect(200, code, "owner reads own clinic's audit metadata")
actions = {entry["action"] for entry in audit_a}
assert "patient.read" in actions, "Patient file reading must be logged"
assert "visits.read" in actions, "Clinical visits reading must be logged"
assert "tooth_findings.read" in actions, "Odontogram reading must be logged"
assert "treatment_plan.read" in actions, "Treatment plans reading must be logged"
assert all("clinicalNote" not in entry and "note" not in entry
           for entry in audit_a), "No clinical notes in audit listing"
expect(403, call("GET", "/api/v1/audit/events", accountant)[0],
       "accountant cannot read security audit events")
code, audit_b = call("GET", "/api/v1/audit/events?limit=100", b)
expect(200, code, "second owner reads only own audit data")
owner_a_id = call("GET", "/api/v1/me", a)[1]["id"]
assert all(e["actorId"] != owner_a_id for e in audit_b), (
    "Other clinic's owner must not appear in tenant B audit listing")

# Platform control plane: metadata-only, separately authenticated, and unable to read clinical data.
admin_email = os.environ["DENTAL_PLATFORM_ADMIN_EMAIL"]
admin_password = os.environ["DENTAL_PLATFORM_ADMIN_PASSWORD"]
code, admin_login = call("POST", "/api/v1/platform/auth/login", data={
    "email": admin_email, "password": admin_password,
})
expect(200, code, "platform admin login")
platform = admin_login["accessToken"]
code, platform_me = call("GET", "/api/v1/me", platform)
expect(200, code, "platform admin session revalidation")
assert platform_me["role"] == "platform_admin" and platform_me["scope"] == "platform"
expect(403, call("GET", "/api/v1/platform/clinics", a)[0],
       "clinic owner cannot access platform directory")
expect(403, call("GET", "/api/v1/patients", platform)[0],
       "platform admin cannot access clinic patient records")

code, overview = call("GET", "/api/v1/platform/overview", platform)
expect(200, code, "platform overview metadata")
assert overview["totalClinics"] >= 2
assert overview["activeClinics"] >= 2
assert overview["suspendedClinics"] == 0
assert overview["activeStaff"] >= 2

code, directory = call("GET", "/api/v1/platform/clinics?status=all&limit=100", platform)
expect(200, code, "platform lists clinic metadata")
clinic_a_id = call("GET", "/api/v1/me", a)[1]["clinicId"]
clinic_b_id = call("GET", "/api/v1/me", b)[1]["clinicId"]
items = directory["items"]
assert {clinic_a_id, clinic_b_id}.issubset({item["id"] for item in items})
expected_fields = {"id", "name", "status", "createdAt", "maxUsers",
                   "suspendedAt", "suspensionReason", "version", "activeStaffCount"}
assert all(set(item.keys()) == expected_fields for item in items)
assert all("patient" not in key.lower() and "clinical" not in key.lower()
           for item in items for key in item)

expect(400, call("GET", "/api/v1/platform/clinics?status=unknown", platform)[0],
       "invalid platform clinic filter rejected")
expect(400, call("POST", "/api/v1/platform/clinics/" + clinic_a_id + "/suspend",
                 platform, {"reason": "no"})[0],
       "short suspension reason rejected")

code, suspended = call("POST", "/api/v1/platform/clinics/" + clinic_a_id + "/suspend",
                       platform, {"reason": "Synthetic policy review"})
expect(200, code, "platform suspends clinic A")
assert suspended["status"] == "suspended"
expect(403, call("GET", "/api/v1/patients", a)[0],
       "suspension blocks an existing clinic JWT")
expect(403, call("POST", "/api/v1/auth/login", data={
    "email": "clinic-a@example.invalid",
    "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
})[0], "suspended clinic cannot obtain a new session")
expect(200, call("GET", "/api/v1/patients", b)[0],
       "suspending clinic A does not affect clinic B")

code, suspended_list = call("GET", "/api/v1/platform/clinics?status=suspended", platform)
expect(200, code, "platform filters suspended clinics")
suspended_a = next(item for item in suspended_list["items"] if item["id"] == clinic_a_id)
assert suspended_a["suspensionReason"] == "Synthetic policy review"

code, platform_audit = call("GET", "/api/v1/platform/audit?limit=100", platform)
expect(200, code, "platform audit log")
assert any(event["action"] == "clinic.suspended" and
           event["clinicId"] == clinic_a_id and
           event["reason"] == "Synthetic policy review"
           for event in platform_audit["items"])
assert all("clinicalNote" not in event and "patientName" not in event
           for event in platform_audit["items"])

code, reactivated = call("POST", "/api/v1/platform/clinics/" + clinic_a_id + "/reactivate",
                         platform, {"reason": "Synthetic review completed"})
expect(200, code, "platform reactivates clinic A")
assert reactivated["status"] == "active"
expect(200, call("GET", "/api/v1/patients", a)[0],
       "reactivation restores valid clinic session access")
expect(409, call("POST", "/api/v1/platform/clinics/" + clinic_a_id + "/reactivate",
                 platform, {"reason": "Duplicate reactivation"})[0],
       "duplicate clinic reactivation rejected")

print("All synthetic API smoke tests passed.")
