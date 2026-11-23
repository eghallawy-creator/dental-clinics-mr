#!/usr/bin/env python3
"""Black-box API smoke test with synthetic data only (no external packages)."""
import base64
import hashlib
import hmac
import json
import secrets
import time
import os
import uuid
from datetime import datetime, timedelta, timezone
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

a = login("clinic-a@example.invalid")
b = login("clinic-b@example.invalid")
assert call("GET", "/api/v1/me", a)[1]["clinicId"] != call("GET", "/api/v1/me", b)[1]["clinicId"]
# Device registry/lease checks use fresh random synthetic keys, never real devices.
def b64url(value):
    return base64.urlsafe_b64encode(value).decode().rstrip("=")

owner_me = call("GET", "/api/v1/me", a)[1]
device_id = str(uuid.uuid4())
device_secret = secrets.token_bytes(32)
registration = {"deviceId": device_id, "deviceName": "SYNTHETIC DEVICE",
                "deviceSecret": b64url(device_secret)}
expect(400, call("POST", "/api/v1/devices/register", a, {
    **registration, "deviceSecret": "invalid",
})[0], "invalid device proof key rejected")
expect(201, call("POST", "/api/v1/devices/register", a, registration)[0], "register device in clinic A")
expect(200, call("POST", "/api/v1/devices/register", a, registration)[0], "same device registration retry")
expect(409, call("POST", "/api/v1/devices/register", a, {
    **registration, "deviceSecret": b64url(secrets.token_bytes(32)),
})[0], "device proof key cannot be replaced by retry")
expect(404, call("POST", "/api/v1/devices/" + device_id + "/revoke", b)[0], "clinic B cannot revoke clinic A device")

def lease_proof(issued_at, secret=device_secret):
    nonce = b64url(secrets.token_bytes(24))
    message = ("dental-offline-lease-request-v1\n" + owner_me["clinicId"] + "\n" +
               owner_me["id"] + "\n" + device_id + "\n" + str(issued_at) + "\n" + nonce)
    return {"deviceId": device_id, "issuedAt": issued_at, "nonce": nonce,
            "proof": b64url(hmac.new(secret, message.encode(), hashlib.sha256).digest())}

proof_time = int(time.time())
proof = lease_proof(proof_time)
status, lease = call("POST", "/api/v1/devices/offline-lease", a, proof)
expect(200, status, "active registered device receives offline lease")
parts = lease["leaseToken"].split(".")
header = json.loads(base64.urlsafe_b64decode(parts[0] + "=" * (-len(parts[0]) % 4)))
claims = json.loads(base64.urlsafe_b64decode(parts[1] + "=" * (-len(parts[1]) % 4)))
assert header["alg"] == "RS256" and header["kid"] != device_id
assert claims["device_id"] == device_id and claims["clinic_id"] == owner_me["clinicId"]
assert claims["exp"] - claims["iat"] == 12 * 60 * 60
expect(409, call("POST", "/api/v1/devices/offline-lease", a, proof)[0], "offline renewal proof replay rejected")
expect(403, call("POST", "/api/v1/devices/offline-lease", a,
                 lease_proof(proof_time + 1, secrets.token_bytes(32)))[0], "invalid device renewal HMAC rejected")

# Registration count is serializable: concurrent attempts cannot exceed five.
def register_extra(_):
    return call("POST", "/api/v1/devices/register", a, {
        "deviceId": str(uuid.uuid4()), "deviceName": "SYNTHETIC EXTRA DEVICE",
        "deviceSecret": b64url(secrets.token_bytes(32)),
    })[0]
with ThreadPoolExecutor(max_workers=5) as pool:
    registration_codes = list(pool.map(register_extra, range(5)))
assert set(registration_codes) <= {201, 409}, registration_codes
for _ in range(5):
    if register_extra(None) == 409:
        break
status, devices = call("GET", "/api/v1/devices", a)
expect(200, status, "owner reads metadata-only device registry")
assert len([d for d in devices if d["active"]]) == 5
assert all(set(d) == {"deviceId", "userId", "deviceName", "active", "createdAt", "lastSeenAt", "revokedAt"} for d in devices)
expect(409, register_extra(None), "sixth active device rejected")
expect(200, call("POST", "/api/v1/devices/" + device_id + "/revoke", a)[0], "owner revokes device")
expect(200, call("POST", "/api/v1/devices/" + device_id + "/revoke", a)[0], "device revocation retry is idempotent")
expect(409, call("POST", "/api/v1/devices/register", a, registration)[0], "revoked device cannot silently re-enroll")
expect(403, call("POST", "/api/v1/devices/offline-lease", a,
                 lease_proof(proof_time + 2))[0], "revoked device cannot renew lease")
assert call("GET", "/api/v1/devices", b)[1] == []

expect(409, call("POST", "/api/v1/staff", b, {
    "name": "Cross-clinic duplicate email",
    "email": "clinic-a@example.invalid",
    "password": os.environ["DENTAL_BOOTSTRAP_PASSWORD"],
    "role": "assistant",
})[0], "global staff email uniqueness returns conflict without exposing cross-clinic Staff rows")

op_id = str(uuid.uuid4())
patient_id = str(uuid.uuid4())
data = {"id": patient_id, "operationId": op_id, "name": "Synthetic Patient A", "phone": "0000"}
status, result = call("POST", "/api/v1/patients", a, data)
expect(201, status, "create patient in clinic A with client-generated ID")
patient_a = result["id"]
assert patient_a == patient_id, "API must preserve the client-generated patient ID"
expect(200, call("POST", "/api/v1/patients", a, data)[0], "patient idempotent retry")
expect(409, call("POST", "/api/v1/patients", a,
    dict(data, id=str(uuid.uuid4())))[0],
    "patient retry rejects changed client record ID")
expect(200, call("GET", "/api/v1/patients/" + patient_a, a)[0], "clinic A reads own patient")
expect(404, call("GET", "/api/v1/patients/" + patient_a, b)[0], "clinic B cannot read patient A")
expect(404, call("POST", "/api/v1/visits", b, {
    "id": str(uuid.uuid4()), "operationId": str(uuid.uuid4()),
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

visit_input = {
    "id": str(uuid.uuid4()),
    "operationId": str(uuid.uuid4()),
    "patientId": patient_a, "toothFdi": 36, "note": "Synthetic note",
}
visit_status, visit = call("POST", "/api/v1/visits", a, visit_input)
expect(201, visit_status, "new clinical visit")
visit_id = visit["id"]
retry_status, retry_visit = call("POST", "/api/v1/visits", a, visit_input)
expect(200, retry_status, "clinical visit idempotent retry")
assert retry_visit["id"] == visit_id and retry_visit["repeated"] is True
expect(409, call("POST", "/api/v1/visits", a,
    dict(visit_input, note="Changed synthetic note"))[0],
    "clinical visit retry rejects changed payload")
expect(409, call("POST", "/api/v1/visits", a,
    dict(visit_input, id=str(uuid.uuid4())))[0],
    "clinical visit retry rejects changed client record ID")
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
code, repeated_assignment = call("PUT", "/api/v1/platform/clinics/" + new_clinic_id + "/subscription",
    platform, {"planId": plan_id, "status": "active", "startsAt": "2026-11-22T00:00:00Z"})
expect(200, code, "subscription PUT retry preserves current assignment")
assert repeated_assignment["id"] == subscription_id and repeated_assignment["repeated"] is True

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

print("All synthetic API smoke tests passed.")
