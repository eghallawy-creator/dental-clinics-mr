#!/usr/bin/env python3
"""Real PostgreSQL-backed offline-upload checks; generated fictitious data only.

Bootstrap clinic-sync-a@example.invalid and clinic-sync-b@example.invalid first.
Run against a fresh API process (the login limiter is deliberately not disabled).
This tests the upload API, not PowerSync replication or physical device storage.
"""
import base64
import copy
import json
import os
import urllib.error
import urllib.request
import uuid

BASE = os.environ.get("DENTAL_TEST_BASE", "http://127.0.0.1:5000")
PASSWORD = os.environ["DENTAL_BOOTSTRAP_PASSWORD"]


def uid():
    return str(uuid.uuid4())


def call(method, path, token=None, data=None, expected=200):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(BASE + path, method=method, headers=headers,
        data=None if data is None else json.dumps(data).encode())
    try:
        with urllib.request.urlopen(req, timeout=15) as response:
            status, raw = response.status, response.read()
    except urllib.error.HTTPError as error:
        status, raw = error.code, error.read()
    assert status == expected, f"{method} {path}: expected {expected}, got {status}: {raw[:300]!r}"
    return json.loads(raw) if raw else None


def login(email):
    return call("POST", "/api/v1/auth/login", data={"email": email, "password": PASSWORD})["accessToken"]


def register(token):
    device = uid()
    call("POST", "/api/v1/devices/register", token, {
        "deviceId": device, "deviceName": "SYNTHETIC SYNC TEST",
        "deviceSecret": base64.urlsafe_b64encode(os.urandom(32)).decode().rstrip("=")}, 201)
    return device


def put(patient, op_id):
    return {"opId": op_id, "op": "PUT", "table": "patients", "id": patient,
        "data": {"operation_id": uid(), "name": "SYNTHETIC SYNC PATIENT", "phone": "0000"}}


def patch(patient, op_id, version, name):
    return {"opId": op_id, "op": "PATCH", "table": "patients", "id": patient,
        "data": {"name": name}, "previousValues": {"version": version}}


a = login("clinic-sync-a@example.invalid")
b = login("clinic-sync-b@example.invalid")
da, db = register(a), register(b)
client = uid()


def upload(token, device, operations, expected=200):
    return call("POST", "/api/v1/sync/upload", token, {
        "clientId": client, "deviceId": device, "operations": operations}, expected)


call("GET", "/health/ready")
upload(None, da, [put(uid(), 1)], 401)
patient, foreign = uid(), uid()
creation = put(patient, 1)
assert upload(a, da, [creation])["acceptedCount"] == 1
upload(a, da, [creation])
assert call("GET", "/api/v1/patients/" + patient, a)["version"] == 1
changed_retry = copy.deepcopy(creation)
changed_retry["data"]["name"] = "MISMATCHED SYNTHETIC RETRY"
assert upload(a, da, [changed_retry], 409)["conflicts"][0]["reason"] == "client_operation_id_reused"
upload(b, db, [put(foreign, 1)])
call("GET", "/api/v1/patients/" + patient, b, expected=404)
upload(a, db, [put(uid(), 2)], 403)
denied = upload(a, da, [patch(foreign, 2, 1, "FORBIDDEN")], 409)
assert denied["conflicts"][0]["reason"] == "record_not_found"
assert "server" not in denied["conflicts"][0], "foreign data leaked in conflict response"
upload(a, da, [patch(patient, 2, 1, "SYNTHETIC UPDATED")])
stale = upload(a, da, [patch(patient, 3, 1, "STALE")], 409)
assert stale["conflicts"][0]["reason"] == "stale_version"
assert stale["conflicts"][0]["server"]["version"] == 2
print("PASS: upload create, retry, mismatch, tenant/device isolation and version conflicts")

# SaveChanges occurs before the later conflict: the request-wide RLS transaction
# must roll back the earlier patient, audit row and operation receipt together.
rolled_back = uid()
batch = [put(rolled_back, 3), patch(patient, 4, 1, "RETRY AFTER CONFLICT")]
upload(a, da, batch, 409)
call("GET", "/api/v1/patients/" + rolled_back, a, expected=404)
assert call("GET", "/api/v1/patients/" + patient, a)["version"] == 2
batch[1]["previousValues"]["version"] = 2
upload(a, da, batch)
upload(a, da, batch)
assert call("GET", "/api/v1/patients/" + patient, a)["version"] == 3
print("PASS: failed batch rolls back records/receipts; corrected batch and retries are atomic")

upload(a, da, [dict(put(uid(), 5), table="Staff")], 422)
upload(a, da, [dict(put(uid(), 5), op="DELETE")], 422)
upload(a, da, [put(uid(), i) for i in range(5, 106)], 400)
invalid = patch(patient, 5, 3, "INVALID FIELD")
invalid["data"]["clinic_id"] = uid()
upload(a, da, [invalid], 422)

accountant_email = "sync-accountant-" + uid() + "@example.invalid"
call("POST", "/api/v1/staff", a, {"name": "SYNTHETIC ACCOUNTANT", "email": accountant_email,
    "password": PASSWORD, "role": "accountant"}, 201)
accountant = login(accountant_email)
upload(accountant, da, [put(uid(), 5)], 403)
print("PASS: unauthorized role, unknown tables, deletion, tenant field injection and oversized batches denied")

call("POST", "/api/v1/devices/" + da + "/revoke", a)
upload(a, da, [put(uid(), 5)], 403)
call("POST", "/api/v1/sync/token", a, {"deviceId": da}, 403)
print("PASS: revoked device cannot upload or receive sync credentials")
print("PASS: offline upload API checks complete; remote replication remains a separate acceptance gate")
