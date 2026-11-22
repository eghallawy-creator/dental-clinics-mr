#!/usr/bin/env python3
"""Black-box API smoke test with synthetic data only."""
import base64
import hashlib
import hmac
import json
import os
import time
import uuid
from datetime import datetime, timedelta, timezone
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding, rsa

base = os.environ.get("DENTAL_TEST_BASE", "http://127.0.0.1:5000")
last_headers = {}

def call(method, path, token=None, data=None, extra_headers=None):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    if extra_headers:
        headers.update(extra_headers)
    raw = None
    if data is not None:
        raw = json.dumps(data).encode("utf-8")
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(base + path, data=raw, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            last_headers.clear()
            last_headers.update(response.headers.items())
            payload = response.read()
            return response.status, json.loads(payload) if payload else None
    except urllib.error.HTTPError as e:
        last_headers.clear()
        last_headers.update(e.headers.items())
        payload = e.read()
        return e.code, json.loads(payload) if payload else None

def expect(code, actual, label):
    assert code == actual, f"{label}: expected {code}, got {actual}"
    print("PASS:", label)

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
expect(401, call("POST", "/api/v1/auth/login", data={
    "email": "clinic-a@example.invalid' OR '1'='1' --",
    "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
})[0], "SQL injection in login email cannot authenticate")

a = login("clinic-a@example.invalid")
assert not any(key.lower() == "set-cookie" for key in last_headers), (
    "Authentication must return bearer tokens in JSON, not ambient cookies"
)
print("PASS: authentication does not issue ambient cookies")
expect(401, call("GET", "/api/v1/patients",
    extra_headers={"Cookie": "access_token=" + a})[0],
    "cookie-only token is not accepted (bearer authentication)")
header, payload, signature = a.split(".")
tampered_signature = ("A" if signature[0] != "A" else "B") + signature[1:]
tampered_token = ".".join((header, payload, tampered_signature))
expect(401, call("GET", "/api/v1/me", tampered_token)[0],
       "tampered JWT signature rejected")

b = login("clinic-b@example.invalid")
me_a = call("GET", "/api/v1/me", a)[1]
me_b = call("GET", "/api/v1/me", b)[1]
assert me_a["clinicId"] != me_b["clinicId"]

# Enroll one synthetic device in each clinic before requesting device-bound
# PowerSync credentials. These are separate from the offline-lease test devices.
sync_device_id_a = str(uuid.uuid4())
sync_device_secret_a = "YWJjZGVmMDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODk"
sync_device_id_b = str(uuid.uuid4())
sync_device_secret_b = "ZmVkY2JhOTg3NjU0MzIxMGZlZGNiYTk4NzY1NDMyMTA"
for token, device_id, device_secret in (
    (a, sync_device_id_a, sync_device_secret_a),
    (b, sync_device_id_b, sync_device_secret_b),
):
    code, _ = call("POST", "/api/v1/devices/register", token, {
        "deviceId": device_id,
        "deviceName": "Synthetic PowerSync Token Device",
        "deviceSecret": device_secret,
    })
    expect(201, code, "enroll synthetic device before issuing PowerSync token")

# PowerSync receives a separate five-minute RS256 token bound to an active
# TrustedDevice. The API publishes only its public key through JWKS.
expect(400, call("POST", "/api/v1/sync/token", a, {"deviceId": str(uuid.UUID(int=0))})[0],
       "empty device identity cannot obtain a PowerSync token")
expect(403, call("POST", "/api/v1/sync/token", a, {"deviceId": str(uuid.uuid4())})[0],
       "unregistered device cannot obtain a PowerSync token")
jwks_status, jwks = call("GET", "/api/v1/sync/jwks")
expect(200, jwks_status, "public PowerSync JWKS endpoint is available")

def b64url_decode(value):
    return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))

def verify_power_sync_token(token):
    header_b64, payload_b64, signature_b64 = token.split(".")
    header = json.loads(b64url_decode(header_b64).decode("utf-8"))
    claims = json.loads(b64url_decode(payload_b64).decode("utf-8"))
    assert header["alg"] == "RS256", "PowerSync token must use RS256"
    jwk = next((item for item in jwks["keys"] if item["kid"] == header["kid"]), None)
    assert jwk is not None, "PowerSync token key ID is absent from JWKS"
    modulus = int.from_bytes(b64url_decode(jwk["n"]), "big")
    exponent = int.from_bytes(b64url_decode(jwk["e"]), "big")
    public_key = rsa.RSAPublicNumbers(exponent, modulus).public_key()
    public_key.verify(
        b64url_decode(signature_b64),
        (header_b64 + "." + payload_b64).encode("ascii"),
        padding.PKCS1v15(),
        hashes.SHA256(),
    )
    return claims

sync_status, sync_result = call("POST", "/api/v1/sync/token", a, {"deviceId": sync_device_id_a})
expect(200, sync_status, "clinic staff receives device-bound PowerSync sync token")
sync_token = sync_result["accessToken"]
sync_claims = verify_power_sync_token(sync_token)
assert sync_claims["iss"] == "dental-mr-sync"
assert sync_claims["aud"] == "dental-powersync"
assert sync_claims["sub"] == me_a["id"]
assert sync_claims["clinic_id"] == me_a["clinicId"]
assert sync_claims["scope"] == "clinic_sync:read"
assert sync_claims["device_id"] == sync_device_id_a
assert sync_claims["parameters"] == {
    "clinic_id": me_a["clinicId"], "role": "owner",
    "device_id": sync_device_id_a, "scope": "clinic_sync:read"
}
assert 0 < sync_claims["exp"] - sync_claims["iat"] <= 300
assert sync_result["expiresInSeconds"] == 300
assert sync_result["endpoint"] == os.environ["DENTAL_POWERSYNC_ENDPOINT"]
code, sync_b_result = call("POST", "/api/v1/sync/token", b, {"deviceId": sync_device_id_b})
expect(200, code, "second clinic receives its own PowerSync token")
sync_b_claims = verify_power_sync_token(sync_b_result["accessToken"])
assert sync_b_claims["parameters"]["clinic_id"] == me_b["clinicId"]
assert sync_b_claims["device_id"] == sync_device_id_b
assert sync_b_claims["parameters"]["device_id"] == sync_device_id_b
assert sync_b_claims["parameters"]["clinic_id"] != sync_claims["parameters"]["clinic_id"]
print("PASS: RS256 PowerSync tokens are signed, short-lived and clinic-scoped")
code, sync_audit = call("GET", "/api/v1/audit/events?limit=100", a)
expect(200, code, "owner can review PowerSync token issuance audit")
assert any(event["action"] == "sync.token.issued" and
           event["subject"] == "device" for event in sync_audit)
assert all("accessToken" not in event and "token" not in event
           for event in sync_audit), "Sync audit must never contain bearer tokens"

# Trusted-device registration and bounded offline lease use a separate,
# per-installation secret. Only the encrypted form is persisted by the API.
device_id = str(uuid.uuid4())
device_secret = "YWJjZGVmMDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODk"
device_secret_bytes = base64.urlsafe_b64decode(
    device_secret + "=" * (-len(device_secret) % 4)
)
device_name = "Synthetic CI Device"
code, registration = call("POST", "/api/v1/devices/register", a, {
    "deviceId": device_id,
    "deviceName": device_name,
    "deviceSecret": device_secret,
})
expect(201, code, "register trusted synthetic device over loopback development transport")
assert registration["deviceId"] == device_id and registration["active"] is True

code, devices = call("GET", "/api/v1/devices", a)
expect(200, code, "clinic owner lists trusted devices")
assert any(item["deviceId"] == device_id and item["active"] for item in devices)
assert all("secret" not in key.lower() and "ciphertext" not in key.lower()
           for item in devices for key in item), "device list must not expose proof keys"
expect(200, call("GET", "/api/v1/devices", b)[0],
       "other clinic can only see its own device registry")
assert all(item["deviceId"] != device_id for item in call("GET", "/api/v1/devices", b)[1])

device_id_b = str(uuid.uuid4())
device_secret_b = "ZmVkY2JhOTg3NjU0MzIxMGZlZGNiYTk4NzY1NDMyMTA"
code, registration_b = call("POST", "/api/v1/devices/register", b, {
    "deviceId": device_id_b,
    "deviceName": "Synthetic CI Device B",
    "deviceSecret": device_secret_b,
})
expect(201, code, "register clinic B's separate trusted device")
assert registration_b["deviceId"] == device_id_b

issued_at = int(time.time())
nonce = base64.urlsafe_b64encode(os.urandom(24)).decode("ascii").rstrip("=")
proof_message = (
    "dental-offline-lease-request-v1\n"
    f"{me_a['clinicId']}\n{me_a['id']}\n{device_id}\n{issued_at}\n{nonce}"
).encode("utf-8")
proof = base64.urlsafe_b64encode(
    hmac.new(device_secret_bytes, proof_message, hashlib.sha256).digest()
).decode("ascii").rstrip("=")
lease_request = {
    "deviceId": device_id,
    "issuedAt": issued_at,
    "nonce": nonce,
    "proof": proof,
}
code, lease_result = call("POST", "/api/v1/devices/offline-lease", a, lease_request)
expect(200, code, "issue a device-bound offline authorization lease")
lease_token = lease_result["leaseToken"]
lease_header_b64, lease_payload_b64, lease_signature_b64 = lease_token.split(".")
lease_signing_input = (lease_header_b64 + "." + lease_payload_b64).encode("ascii")
expected_lease_signature = base64.urlsafe_b64encode(
    hmac.new(device_secret_bytes, lease_signing_input, hashlib.sha256).digest()
).decode("ascii").rstrip("=")
assert hmac.compare_digest(lease_signature_b64, expected_lease_signature)
lease_header = json.loads(base64.urlsafe_b64decode(
    lease_header_b64 + "=" * (-len(lease_header_b64) % 4)
).decode("utf-8"))
lease_claims = json.loads(base64.urlsafe_b64decode(
    lease_payload_b64 + "=" * (-len(lease_payload_b64) % 4)
).decode("utf-8"))
assert lease_header["alg"] == "HS256" and lease_header["kid"] == device_id
assert lease_claims["iss"] == "dental-mr-offline"
assert lease_claims["aud"] == "dental-offline"
assert lease_claims["sub"] == me_a["id"]
assert lease_claims["clinic_id"] == me_a["clinicId"]
assert lease_claims["device_id"] == device_id
assert lease_claims["role"] == "owner"
assert lease_claims["scope"] == "clinical_offline:read"
assert lease_claims["offline_write"] == "patients"
assert lease_claims["exp"] - lease_claims["iat"] == 12 * 60 * 60
print("PASS: offline lease is HMAC-signed, role-scoped and expires within 12 hours")
expect(401, call("POST", "/api/v1/devices/offline-lease", a, lease_request)[0],
       "offline lease proof nonce and timestamp cannot be replayed")

code, device_sync = call("POST", "/api/v1/sync/token", a, {"deviceId": device_id})
expect(200, code, "PowerSync token is issued for an active trusted device")
device_sync_payload = json.loads(base64.urlsafe_b64decode(
    device_sync["accessToken"].split(".")[1] +
    "=" * (-len(device_sync["accessToken"].split(".")[1]) % 4)
).decode("utf-8"))
assert device_sync_payload["device_id"] == device_id
assert device_sync_payload["parameters"]["device_id"] == device_id

expect(403, call("POST", "/api/v1/devices/offline-lease", b, lease_request)[0],
       "another clinic cannot renew a device offline lease")
expect(409, call("POST", "/api/v1/staff", b, {
    "name": "Cross-clinic duplicate email",
    "email": "clinic-a@example.invalid",
    "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
    "role": "assistant",
})[0], "global staff email uniqueness returns conflict without exposing cross-clinic Staff rows")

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

# Prescription workflow: synthetic-only FHIR MedicationRequest-style order.
rx_path = "/api/v1/patients/" + patient_a + "/medication-requests"
rx_input = {
    "operationId": str(uuid.uuid4()),
    "medicationCode": "SYNTH-MED-001",
    "medicationName": "SYNTHETIC AMOXICILLIN",
    "strength": "500 mg",
    "form": "capsule",
    "dose": "1 capsule",
    "route": "oral",
    "frequency": "every 8 hours",
    "durationDays": 5,
    "quantity": 15,
    "quantityUnit": "capsule",
    "refillsAllowed": 0,
    "instructions": "SYNTHETIC TEST ONLY - NOT FOR CLINICAL USE",
    "priority": "routine",
    "substitutionAllowed": False,
}
code, rx = call("POST", rx_path, a, rx_input)
expect(201, code, "dentist creates a draft prescription")
rx_id = rx["id"]
expect(200, call("POST", rx_path, a, rx_input)[0], "prescription operation UUID is idempotent")
expect(409, call("POST", rx_path, a,
                 dict(rx_input, medicationName="SYNTHETIC DIFFERENT DRUG"))[0],
       "prescription retry rejects a changed medication payload")
expect(400, call("POST", rx_path, a,
                 dict(rx_input, operationId=str(uuid.uuid4()), durationDays=0))[0],
       "invalid prescription duration rejected")
code, rx_list = call("GET", rx_path, a)
expect(200, code, "clinical user lists prescriptions for own patient")
assert any(item["id"] == rx_id and item["status"] == "draft" for item in rx_list)
expect(404, call("GET", rx_path, b)[0], "other clinic cannot list prescriptions for clinic A patient")
expect(404, call("POST", rx_path, b,
                 dict(rx_input, operationId=str(uuid.uuid4())))[0],
       "other clinic cannot prescribe for clinic A patient")

sign_path = "/api/v1/medication-requests/" + rx_id + "/sign"
code, signed_rx = call("POST", sign_path, a, {"version": 1})
expect(200, code, "prescriber signs own prescription")
assert signed_rx["status"] == "active" and signed_rx["version"] == 2
expect(200, call("POST", sign_path, a, {"version": 1})[0],
       "prescription signing retry is idempotent")
code, print_data = call("GET", "/api/v1/medication-requests/" + rx_id + "/print-data", a)
expect(200, code, "authorized clinician reads prescription print projection")
assert print_data["documentType"] == "prescription"
assert print_data["patientName"] == "Synthetic Patient A"
assert "diagnosis" not in print_data and "clinicalNote" not in print_data
expect(404, call("GET", "/api/v1/medication-requests/" + rx_id + "/print-data", b)[0],
       "other clinic cannot read prescription print projection")

cancel_path = "/api/v1/medication-requests/" + rx_id + "/cancel"
cancel_input = {"version": 2, "reason": "Synthetic test cancellation"}
code, cancelled_rx = call("POST", cancel_path, a, cancel_input)
expect(200, code, "prescriber cancels an active prescription with a reason")
assert cancelled_rx["status"] == "cancelled" and cancelled_rx["version"] == 3
expect(200, call("POST", cancel_path, a, cancel_input)[0],
       "prescription cancellation retry is idempotent")
expect(409, call("GET", "/api/v1/medication-requests/" + rx_id + "/print-data", a)[0],
       "cancelled prescription cannot be printed as active")


# PowerSync API upload lane: client-generated patient IDs, atomic receipts,
# optimistic concurrency and cross-clinic denial, all against real PostgreSQL.
offline_patient_id = str(uuid.uuid4())
offline_operation_id = str(uuid.uuid4())
offline_client_id = str(uuid.uuid4())
offline_put = {
    "opId": 1,
    "op": "PUT",
    "table": "patients",
    "id": offline_patient_id,
    "data": {
        "operation_id": offline_operation_id,
        "name": "FAKE OFFLINE PATIENT",
        "phone": "00000001",
        "version": 1,
        "updated_at": "2026-11-22T00:00:00Z",
    },
    "previousValues": None,
}
sync_batch = {"clientId": offline_client_id, "deviceId": device_id, "operations": [offline_put]}
code, uploaded = call("POST", "/api/v1/sync/upload", a, sync_batch)
expect(200, code, "PowerSync offline patient upload committed")
assert uploaded["acceptedCount"] == 1
expect(200, call("POST", "/api/v1/sync/upload", a, sync_batch)[0],
       "PowerSync upload replay is idempotent")
created_offline = call("GET", "/api/v1/patients/" + offline_patient_id, a)[1]
assert created_offline["name"] == "FAKE OFFLINE PATIENT"
assert created_offline["version"] == 1

# The upload contract is an explicit field allowlist; client-supplied security
# fields, nested values and malformed scalar types must fail closed.
forged_patient_id = str(uuid.uuid4())
forged_put = dict(offline_put)
forged_put["opId"] = 10
forged_put["id"] = forged_patient_id
forged_put["data"] = dict(
    offline_put["data"],
    operation_id=str(uuid.uuid4()),
    password_hash="must-never-be-accepted",
)
code, forged_result = call("POST", "/api/v1/sync/upload", a, {
    "clientId": offline_client_id, "deviceId": device_id, "operations": [forged_put]
})
expect(422, code, "PowerSync rejects fields outside the patient upload allowlist")
assert forged_result["error"] == "invalid_offline_patient_payload"
expect(404, call("GET", "/api/v1/patients/" + forged_patient_id, a)[0],
       "rejected PowerSync payload creates no patient")

malformed_phone_put = dict(offline_put)
malformed_phone_put["opId"] = 11
malformed_phone_put["id"] = str(uuid.uuid4())
malformed_phone_put["data"] = dict(
    offline_put["data"], operation_id=str(uuid.uuid4()), phone=["not", "a", "string"]
)
code, malformed_phone_result = call("POST", "/api/v1/sync/upload", a, {
    "clientId": offline_client_id, "deviceId": device_id, "operations": [malformed_phone_put]
})
expect(422, code, "PowerSync rejects malformed phone JSON types")

duplicate_op_a = dict(offline_put)
duplicate_op_b = dict(offline_put)
duplicate_op_a["opId"] = duplicate_op_b["opId"] = 12
duplicate_op_a["id"] = str(uuid.uuid4())
duplicate_op_b["id"] = str(uuid.uuid4())
duplicate_op_a["data"] = dict(offline_put["data"], operation_id=str(uuid.uuid4()))
duplicate_op_b["data"] = dict(offline_put["data"], operation_id=str(uuid.uuid4()))
expect(400, call("POST", "/api/v1/sync/upload", a, {
    "clientId": offline_client_id, "deviceId": device_id,
    "operations": [duplicate_op_a, duplicate_op_b]
})[0], "PowerSync rejects duplicate operation sequence IDs in one batch")

offline_patch = {
    "opId": 2,
    "op": "PATCH",
    "table": "patients",
    "id": offline_patient_id,
    "data": {"name": "FAKE OFFLINE PATIENT UPDATED"},
    "previousValues": {"version": 1},
}
patch_batch = {"clientId": offline_client_id, "deviceId": device_id, "operations": [offline_patch]}

malformed_patch = dict(offline_patch)
malformed_patch["opId"] = 20
malformed_patch["data"] = {"name": "FAKE INVALID PATCH", "password_hash": "not-allowed"}
expect(422, call("POST", "/api/v1/sync/upload", a, {
    "clientId": offline_client_id, "deviceId": device_id,
    "operations": [malformed_patch]
})[0], "PowerSync rejects unknown fields in patient PATCH")
expect(200, call("POST", "/api/v1/sync/upload", a, patch_batch)[0],
       "PowerSync patient update applies with matching base version")
expect(200, call("POST", "/api/v1/sync/upload", a, patch_batch)[0],
       "PowerSync patient update retry is idempotent")
updated_offline = call("GET", "/api/v1/patients/" + offline_patient_id, a)[1]
assert updated_offline["name"] == "FAKE OFFLINE PATIENT UPDATED"
assert updated_offline["version"] == 2

stale_patch = dict(offline_patch)
stale_patch["opId"] = 3
stale_patch["data"] = {"name": "FAKE STALE DEVICE EDIT"}
stale_batch = {"clientId": offline_client_id, "deviceId": device_id, "operations": [stale_patch]}
code, stale = call("POST", "/api/v1/sync/upload", a, stale_batch)
expect(409, code, "stale PowerSync update returns a conflict")
assert stale["conflicts"][0]["reason"] == "stale_version"
assert stale["conflicts"][0]["server"]["version"] == 2
expect(409, call("POST", "/api/v1/sync/upload", a, stale_batch)[0],
       "stale PowerSync operation remains deterministically rejected")

# Reusing a client operation sequence number with changed content must not be
# acknowledged as a retry or mutate a second patient.
changed_replay = dict(offline_put)
changed_replay["data"] = dict(offline_put["data"], name="FAKE ALTERED REPLAY")
code, changed_result = call("POST", "/api/v1/sync/upload", a, {
    "clientId": offline_client_id, "deviceId": device_id, "operations": [changed_replay]
})
expect(409, code, "PowerSync client operation ID cannot be reused with new payload")
assert changed_result["conflicts"][0]["reason"] == "client_operation_id_reused"

# A clinic cannot use a sync upload to read or mutate another clinic's patient.
cross_tenant_patch = dict(offline_patch)
cross_tenant_patch["opId"] = 1
code, cross_tenant = call("POST", "/api/v1/sync/upload", b, {
    "clientId": str(uuid.uuid4()), "deviceId": device_id_b, "operations": [cross_tenant_patch]
})
expect(409, code, "PowerSync upload cannot cross clinic boundaries")
assert cross_tenant["conflicts"][0]["reason"] == "record_not_found"

# The first upload lane is deliberately patient-only; other clinical tables
# cannot be made writable by submitting arbitrary table names.
code, rejected_table = call("POST", "/api/v1/sync/upload", a, {
    "clientId": str(uuid.uuid4()),
    "deviceId": device_id,
    "operations": [{
        "opId": 1, "op": "PUT", "table": "medical_alerts",
        "id": str(uuid.uuid4()), "data": {}, "previousValues": None
    }]
})
expect(422, code, "unimplemented clinical upload tables are explicitly rejected")
assert rejected_table["error"] == "sync_table_not_writable"
expect(401, call("POST", "/api/v1/sync/upload", None, sync_batch)[0],
       "anonymous PowerSync upload is denied")

# Experimental synthetic-only PNG gallery (no real patient images or X-rays).
# Generated 24x24 pixel graphic; this fixture is not copied from Apexo.
synthetic_png = (
    "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAIAAABvFaqvAAAAOElEQVR4nGN49OoLVRDDCDFIrn8BHH3aHwlHuMRHokHEaEYWH4kGDb5YG3wGUYKGsUEAHA0bzE4TNDUAAAAASUVORK5CYII="
)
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
expect(409, call("POST",
    "/api/v1/billing/patients/" + patient_a + "/treatment-invoices", a, {
        "operationId": str(uuid.uuid4()),
        "treatmentPlanItemIds": [plan_id],
    })[0], "billing cannot invoice an incomplete treatment")
expect(200, call("PUT", "/api/v1/treatment-plan/" + plan_id + "/status", a, {
    "status": "accepted", "version": 1
})[0], "doctor accepts treatment plan")
expect(409, call("PUT", "/api/v1/treatment-plan/" + plan_id + "/status", a, {
    "status": "completed", "version": 1
})[0], "stale treatment update rejected")
expect(404, call("PUT", "/api/v1/treatment-plan/" + plan_id + "/status", b, {
    "status": "completed", "version": 2
})[0], "cross-clinic treatment update denied")
expect(200, call("PUT", "/api/v1/treatment-plan/" + plan_id + "/status", a, {
    "status": "in_progress", "version": 2
})[0], "doctor starts treatment")
expect(200, call("PUT", "/api/v1/treatment-plan/" + plan_id + "/status", a, {
    "status": "completed", "version": 3
})[0], "doctor completes treatment")

billable_path = "/api/v1/billing/patients/" + patient_a + "/billable-treatment-items"
code, billable = call("GET", billable_path, a)
expect(200, code, "billing lists completed unbilled treatment items")
assert any(item["id"] == plan_id and item["feeMru"] == 450 for item in billable)
expect(404, call("GET", "/api/v1/billing/patients/" + patient_a +
                 "/billable-treatment-items", b)[0],
       "other clinic cannot inspect patient billable items")

treatment_invoice_operation = str(uuid.uuid4())
treatment_invoice_input = {
    "operationId": treatment_invoice_operation,
    "treatmentPlanItemIds": [plan_id],
}
code, treatment_invoice = call("POST",
    "/api/v1/billing/patients/" + patient_a + "/treatment-invoices",
    a, treatment_invoice_input)
expect(201, code, "create invoice from completed treatment")
treatment_invoice_id = treatment_invoice["id"]
assert treatment_invoice["totalMru"] == 450
expect(200, call("POST",
    "/api/v1/billing/patients/" + patient_a + "/treatment-invoices",
    a, treatment_invoice_input)[0],
    "treatment invoice retry is idempotent")
other_plan_input = {
    "operationId": str(uuid.uuid4()), "toothFdi": 37,
    "procedureName": "FAKE SECOND RESTORATION", "feeMru": 100
}
code, other_plan = call("POST", plan_path, a, other_plan_input)
expect(201, code, "add second synthetic treatment plan item")
other_plan_id = other_plan["id"]
expect(200, call("PUT", "/api/v1/treatment-plan/" + other_plan_id + "/status", a, {
    "status": "accepted", "version": 1
})[0], "accept second treatment")
expect(200, call("PUT", "/api/v1/treatment-plan/" + other_plan_id + "/status", a, {
    "status": "in_progress", "version": 2
})[0], "start second treatment")
expect(200, call("PUT", "/api/v1/treatment-plan/" + other_plan_id + "/status", a, {
    "status": "completed", "version": 3
})[0], "complete second treatment")
expect(409, call("POST",
    "/api/v1/billing/patients/" + patient_a + "/treatment-invoices",
    a, dict(treatment_invoice_input, treatmentPlanItemIds=[other_plan_id]))[0],
    "treatment invoice rejects same operation UUID with a different item set")
code, treatment_detail = call("GET", "/api/v1/invoices/" + treatment_invoice_id, a)
expect(200, code, "billing reads treatment invoice details")
assert treatment_detail["totalMru"] == 450
assert treatment_detail["balanceMru"] == 450
assert len(treatment_detail["lineItems"]) == 1
assert treatment_detail["lineItems"][0]["id"] == plan_id
print_status, invoice_print = call("GET",
    "/api/v1/invoices/" + treatment_invoice_id + "/print-data", a)
expect(200, print_status, "billing reads A4 invoice print projection")
assert invoice_print["documentType"] == "invoice"
assert invoice_print["currency"] == "MRU"
assert invoice_print["patientName"] == "Synthetic Patient A"
assert invoice_print["totalMru"] == 450
assert invoice_print["documentStatus"] == "provisional_tax_configuration_required"
expect(404, call("GET", "/api/v1/invoices/" + treatment_invoice_id, b)[0],
       "other clinic cannot read treatment invoice")
code, remaining_billable = call("GET", billable_path, a)
expect(200, code, "billable treatment list refreshes")
assert all(item["id"] != plan_id for item in remaining_billable)
expect(409, call("PUT", "/api/v1/treatment-plan/" + plan_id + "/status", a, {
    "status": "cancelled", "version": 4
})[0], "billed treatment plan item is immutable")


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

queue_appointment = {
    **appt,
    "operationId": str(uuid.uuid4()),
    "startsAt": "2026-12-04T09:00:00Z",
    "endsAt": "2026-12-04T09:30:00Z",
    "reason": "Synthetic waiting-room queue test",
}
queue_status, queue_created = call("POST", "/api/v1/appointments", a, queue_appointment)
expect(201, queue_status, "create appointment for waiting-room queue")
queue_appointment_id = queue_created["id"]
checkin_status, checked_in = call("POST",
    "/api/v1/appointments/" + queue_appointment_id + "/check-in", a)
expect(200, checkin_status, "reception/owner checks patient in")
assert checked_in["status"] == "checked_in" and checked_in["checkedInAt"] is not None
repeat_status, repeated_checkin = call("POST",
    "/api/v1/appointments/" + queue_appointment_id + "/check-in", a)
expect(200, repeat_status, "check-in retry is idempotent")
assert repeated_checkin["repeated"] is True
queue_status, queue_rows = call("GET", "/api/v1/appointments/queue", a)
expect(200, queue_status, "clinic A reads live waiting-room queue")
queue_row = next(row for row in queue_rows if row["id"] == queue_appointment_id)
assert queue_row["patientName"] == "Synthetic Patient A"
assert queue_row["checkedInAt"] is not None and queue_row["waitMinutes"] >= 0
other_queue_status, other_queue = call("GET", "/api/v1/appointments/queue", b)
expect(200, other_queue_status, "clinic B reads only its own waiting-room queue")
assert all(row["id"] != queue_appointment_id for row in other_queue)
checkout_status, checked_out = call("POST",
    "/api/v1/appointments/" + queue_appointment_id + "/check-out", a)
expect(200, checkout_status, "clinician checks out the arrived patient")
assert checked_out["status"] == "completed" and checked_out["checkedOutAt"] is not None
expect(200, call("POST",
    "/api/v1/appointments/" + queue_appointment_id + "/check-out", a)[0],
    "check-out retry is idempotent")
assert all(row["id"] != queue_appointment_id
           for row in call("GET", "/api/v1/appointments/queue", a)[1])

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

invoice_draft = {
    "operationId": str(uuid.uuid4()),
    "patientId": patient_a, "totalMru": 200, "description": "Synthetic treatment"
}
invoice_status, invoice_result = call("POST", "/api/v1/invoices", a, invoice_draft)
expect(201, invoice_status, "create invoice")
invoice = invoice_result["id"]
expect(200, call("POST", "/api/v1/invoices", a, invoice_draft)[0], "invoice idempotent retry")
expect(409, call("POST", "/api/v1/invoices", a,
    dict(invoice_draft, totalMru=400))[0], "reject conflicting invoice retry")
payment = {
    "invoiceId": invoice, "operationId": str(uuid.uuid4()),
    "amountMru": 50, "method": "cash",
}
payment_status, payment_result = call("POST", "/api/v1/payments", a, payment)
expect(201, payment_status, "create payment")
payment_id = payment_result["id"]
receipt_status, receipt = call("GET", "/api/v1/payments/" + payment_id + "/receipt", a)
expect(200, receipt_status, "billing reads stable payment receipt projection")
assert receipt["amountMru"] == 50 and receipt["patientName"] == "Synthetic Patient A"
assert receipt["receiptNumber"].startswith("RCPT-")
expect(404, call("GET", "/api/v1/payments/" + payment_id + "/receipt", b)[0],
       "other clinic cannot read payment receipt")
sedad_payment = {
    "invoiceId": invoice, "operationId": str(uuid.uuid4()),
    "amountMru": 10, "method": "sedad",
}
expect(201, call("POST", "/api/v1/payments", a, sedad_payment)[0],
       "Mauritanian Sedad payment method is accepted")
expect(200, call("POST", "/api/v1/payments", a, payment)[0], "payment idempotent retry")
expect(409, call("POST", "/api/v1/payments", a, dict(payment, amountMru=175))[0],
       "reject conflicting payment retry")
expect(409, call("POST", "/api/v1/payments", a, {
    "invoiceId": invoice, "operationId": str(uuid.uuid4()), "amountMru": 200, "method": "cash",
})[0], "reject payment exceeding outstanding amount")
expect(409, call("PUT", "/api/v1/patients/" + patient_a, a, {
    "version": 999, "name": "Stale", "phone": "",
})[0], "reject stale patient revision")

# PCM-versioned double-entry ledger: no foreign account codes are seeded by default.
period_status, period_result = call("POST", "/api/v1/finance/periods", a, {
    "code": "SMOKE-FY2026",
    "startsOn": "2026-11-01",
    "endsOn": "2026-12-31",
})
expect(201, period_status, "create clinic fiscal period")
finance_period_id = period_result["id"]
expect(409, call("POST", "/api/v1/finance/periods", a, {
    "code": "SMOKE-OVERLAP",
    "startsOn": "2026-12-01",
    "endsOn": "2027-01-31",
})[0], "reject overlapping fiscal period")

cash_status, cash_result = call("POST", "/api/v1/finance/accounts", a, {
    "code": "TEST-CASH-01", "name": "Synthetic cash account",
    "accountClass": 5, "normalBalance": "debit",
    "pcmVersion": "PCM96", "isPostable": True,
})
expect(201, cash_status, "create PCM-versioned cash ledger account")
revenue_status, revenue_result = call("POST", "/api/v1/finance/accounts", a, {
    "code": "TEST-REV-01", "name": "Synthetic revenue account",
    "accountClass": 7, "normalBalance": "credit",
    "pcmVersion": "PCM96", "isPostable": True,
})
expect(201, revenue_status, "create PCM-versioned revenue ledger account")
cash_account_id = cash_result["id"]
revenue_account_id = revenue_result["id"]

journal_body = {
    "operationId": str(uuid.uuid4()),
    "fiscalPeriodId": finance_period_id,
    "accountingDate": "2026-11-22",
    "description": "Synthetic balanced journal",
    "sourceType": "manual",
    "lines": [
        {"accountId": cash_account_id, "debitMru": 100, "creditMru": 0, "description": "Cash received"},
        {"accountId": revenue_account_id, "debitMru": 0, "creditMru": 100, "description": "Service revenue"},
    ],
}
journal_status, journal_result = call("POST", "/api/v1/finance/journal-entries", a, journal_body)
expect(201, journal_status, "create balanced journal draft")
journal_id = journal_result["id"]
repeat_journal_status, repeat_journal = call("POST", "/api/v1/finance/journal-entries", a, journal_body)
expect(200, repeat_journal_status, "journal create retry is idempotent")
assert repeat_journal["repeated"] is True
unbalanced_body = dict(journal_body, operationId=str(uuid.uuid4()), lines=[
    {"accountId": cash_account_id, "debitMru": 100, "creditMru": 0, "description": "Unbalanced debit"},
    {"accountId": revenue_account_id, "debitMru": 0, "creditMru": 99, "description": "Short credit"},
])
expect(400, call("POST", "/api/v1/finance/journal-entries", a, unbalanced_body)[0],
       "reject unbalanced journal draft")
post_status, posted = call("POST", "/api/v1/finance/journal-entries/" + journal_id + "/post", a)
expect(200, post_status, "post balanced journal")
assert posted["status"] == "posted"
expect(200, call("POST", "/api/v1/finance/journal-entries/" + journal_id + "/post", a)[0],
       "journal posting retry is idempotent")

trial_status, trial = call("GET",
    "/api/v1/finance/reports/trial-balance?periodId=" + finance_period_id, a)
expect(200, trial_status, "read trial balance")
assert trial["isBalanced"] is True and trial["totalDebitMru"] == 100 and trial["totalCreditMru"] == 100
pl_status, pl = call("GET",
    "/api/v1/finance/reports/profit-loss?from=2026-11-01&to=2026-12-31", a)
expect(200, pl_status, "read preliminary profit and loss report")
assert pl["revenueMru"] == 100 and pl["expensesMru"] == 0 and pl["netResultMru"] == 100

reversal_body = {
    "operationId": str(uuid.uuid4()),
    "fiscalPeriodId": finance_period_id,
    "accountingDate": "2026-11-22",
    "description": "Synthetic journal reversal",
}
reverse_status, reversal = call("POST",
    "/api/v1/finance/journal-entries/" + journal_id + "/reverse", a, reversal_body)
expect(201, reverse_status, "post exact journal reversal")
assert reversal["reversalOfId"] == journal_id and reversal["status"] == "posted"
expect(200, call("POST",
    "/api/v1/finance/journal-entries/" + journal_id + "/reverse", a, reversal_body)[0],
    "journal reversal retry is idempotent")
trial_status, reversed_trial = call("GET",
    "/api/v1/finance/reports/trial-balance?periodId=" + finance_period_id, a)
expect(200, trial_status, "trial balance includes reversal")
assert reversed_trial["isBalanced"] is True
assert all(row["balanceMru"] == 0 for row in reversed_trial["accounts"])
pl_status, reversed_pl = call("GET",
    "/api/v1/finance/reports/profit-loss?from=2026-11-01&to=2026-12-31", a)
expect(200, pl_status, "profit and loss reflects reversal")
assert reversed_pl["netResultMru"] == 0
bs_status, balance_sheet = call("GET",
    "/api/v1/finance/reports/balance-sheet-accounts?asOf=2026-12-31", a)
expect(200, bs_status, "read preliminary balance-sheet account balances")
assert all(row["balanceMru"] == 0 for row in balance_sheet["accounts"])
expect(404, call("GET", "/api/v1/finance/journal-entries/" + journal_id, b)[0],
       "other clinic cannot read journal entry")
close_status, closed_period = call("POST",
    "/api/v1/finance/periods/" + finance_period_id + "/close", a)
expect(200, close_status, "close fiscal period with no draft journals")
assert closed_period["status"] == "closed"
expect(409, call("POST", "/api/v1/finance/journal-entries", a,
    dict(journal_body, operationId=str(uuid.uuid4())))[0],
    "reject journal creation in closed fiscal period")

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
                   "suspendedAt", "suspensionReason", "version", "activeStaffCount",
                   "subscription"}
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

# Subscription control plane: create a plan, provision a clinic + owner, assign
# a manual MRU subscription, preserve snapshots, and cancel without deleting users.
expect(403, call("GET", "/api/v1/platform/plans", a)[0],
       "clinic owner cannot read platform plans")
expect(401, call("GET", "/api/v1/platform/plans")[0],
       "anonymous plan catalogue access denied")

code, plan = call("POST", "/api/v1/platform/plans", platform, {
    "code": "ci-starter",
    "name": "CI Starter",
    "description": "Synthetic integration-test plan",
    "monthlyPriceMru": 250.00,
    "maxUsers": 5,
})
expect(201, code, "platform creates MRU subscription plan")
plan_id = plan["id"]
assert plan["currency"] == "MRU" and plan["monthlyPriceMru"] == 250

owner_password = "ProvisionedOwnerPassword_123"
code, provisioned = call("POST", "/api/v1/platform/clinics", platform, {
    "name": "Synthetic Provisioned Clinic",
    "ownerName": "Synthetic Clinic Owner",
    "ownerEmail": "provisioned-owner@example.invalid",
    "ownerPassword": owner_password,
})
expect(201, code, "platform creates clinic and initial owner atomically")
new_clinic_id = provisioned["id"]
assert provisioned["maxUsers"] == 1
assert "ownerPassword" not in provisioned
expect(409, call("POST", "/api/v1/platform/clinics", platform, {
    "name": "Duplicate Email Clinic",
    "ownerName": "Duplicate Owner",
    "ownerEmail": "provisioned-owner@example.invalid",
    "ownerPassword": owner_password,
})[0], "clinic provisioning rejects globally reused owner email")
code, provisioned_login = call("POST", "/api/v1/auth/login", data={
    "email": "provisioned-owner@example.invalid",
    "password": owner_password,
})
expect(200, code, "new clinic owner can sign in")
provisioned_token = provisioned_login["accessToken"]
assert call("GET", "/api/v1/me", provisioned_token)[1]["clinicId"] == new_clinic_id

trial_start = datetime.now(timezone.utc)
trial_end = trial_start + timedelta(days=14)
subscription_end_before_trial = trial_start + timedelta(days=7)
expect(400, call("PUT", "/api/v1/platform/clinics/" + new_clinic_id + "/subscription",
    platform, {
        "planId": plan_id,
        "status": "trial",
        "startsAt": trial_start.isoformat(),
        "trialEndsAt": trial_end.isoformat(),
        "endsAt": subscription_end_before_trial.isoformat(),
    })[0], "subscription end cannot precede the trial end")

code, assigned = call("PUT", "/api/v1/platform/clinics/" + new_clinic_id + "/subscription",
    platform, {
        "planId": plan_id,
        "status": "active",
        "startsAt": "2026-11-22T00:00:00Z",
    })
expect(201, code, "platform assigns active plan to clinic")
subscription_id = assigned["id"]
assert assigned["monthlyPriceMru"] == 250 and assigned["maxUsers"] == 5
code, provisioned_directory = call("GET", "/api/v1/platform/clinics?status=all&limit=100", platform)
expect(200, code, "platform directory shows current plan metadata")
new_clinic_row = next(item for item in provisioned_directory["items"] if item["id"] == new_clinic_id)
assert new_clinic_row["subscription"]["planCode"] == "ci-starter"
assert new_clinic_row["maxUsers"] == 5
code, subscription_list = call("GET", "/api/v1/platform/subscriptions?limit=100", platform)
expect(200, code, "platform lists subscription assignments")
assert any(item["id"] == subscription_id and item["isCurrent"] for item in subscription_list["items"])

# Plan edits affect new assignments; existing subscription keeps its price/seat snapshot.
code, updated_plan = call("PUT", "/api/v1/platform/plans/" + plan_id, platform, {
    "name": "CI Starter Updated",
    "description": "Updated synthetic plan",
    "monthlyPriceMru": 300.00,
    "maxUsers": 8,
    "active": True,
})
expect(200, code, "platform updates plan catalogue")
assert updated_plan["monthlyPriceMru"] == 300 and updated_plan["maxUsers"] == 8
code, subscription_list = call("GET", "/api/v1/platform/subscriptions?limit=100", platform)
expect(200, code, "subscription history remains readable after plan edit")
snapshot = next(item for item in subscription_list["items"] if item["id"] == subscription_id)
assert snapshot["monthlyPriceMru"] == 250 and snapshot["maxUsers"] == 5

# Fill the plan's five account seats, then cancel: existing accounts remain active,
# but the owner-only fallback prevents adding any further account.
for index, role in enumerate(["dentist", "assistant", "reception", "accountant"]):
    expect(201, call("POST", "/api/v1/staff", provisioned_token, {
        "name": "Provisioned Staff " + str(index),
        "email": "provisioned-staff-" + str(index) + "@example.invalid",
        "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
        "role": role,
    })[0], "new plan allows provisioned staff " + role)
expect(409, call("POST", "/api/v1/staff", provisioned_token, {
    "name": "Over Limit", "email": "provisioned-sixth@example.invalid",
    "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"], "role": "assistant",
})[0], "subscription account limit enforced")
assert len(call("GET", "/api/v1/staff", provisioned_token)[1]) == 5

code, cancelled = call("POST", "/api/v1/platform/subscriptions/" + subscription_id + "/cancel",
    platform, {"reason": "Synthetic cancellation test"})
expect(200, code, "platform cancels current subscription")
assert cancelled["status"] == "cancelled" and cancelled["maxUsers"] == 1
assert len(call("GET", "/api/v1/staff", provisioned_token)[1]) == 5
expect(409, call("POST", "/api/v1/staff", provisioned_token, {
    "name": "After Cancellation", "email": "provisioned-after-cancel@example.invalid",
    "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"], "role": "assistant",
})[0], "cancelled subscription prevents adding new accounts without deleting existing users")
code, cancelled_rows = call("GET", "/api/v1/platform/subscriptions?status=cancelled", platform)
expect(200, code, "platform filters cancelled subscription history")
assert any(item["id"] == subscription_id and not item["isCurrent"] for item in cancelled_rows["items"])

# A deactivated plan remains in history but cannot be assigned again.
code, inactive_plan = call("PUT", "/api/v1/platform/plans/" + plan_id, platform, {
    "name": "CI Starter Updated",
    "description": "No new assignments",
    "monthlyPriceMru": 300.00,
    "maxUsers": 8,
    "active": False,
})
expect(200, code, "platform deactivates plan")
expect(400, call("PUT", "/api/v1/platform/clinics/" + new_clinic_id + "/subscription",
    platform, {"planId": plan_id, "status": "active"})[0],
    "inactive plan cannot be assigned")

code, provisioned_audit = call("GET", "/api/v1/platform/audit?limit=100", platform)
expect(200, code, "platform audit includes provisioning and billing metadata")
actions = {event["action"] for event in provisioned_audit["items"]}
assert {"clinic.created", "plan.created", "plan.updated",
        "subscription.assigned", "subscription.cancelled"}.issubset(actions)

# Exercise the fixed-window login limiter after all required synthetic logins.
rate_limit_statuses = []
for _ in range(12):
    status, _ = call("POST", "/api/v1/auth/login", data={
        "email": "rate-limit-" + uuid.uuid4().hex + "@example.invalid",
        "password": "Synthetic-invalid-password-only",
    })
    rate_limit_statuses.append(status)
assert 429 in rate_limit_statuses, (
    "Repeated invalid login attempts must trigger HTTP 429; got " +
    repr(rate_limit_statuses)
)
print("PASS: repeated invalid login attempts are rate limited")

print("All synthetic API smoke tests passed.")
