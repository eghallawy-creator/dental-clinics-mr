#!/usr/bin/env python3
"""Synthetic business workflows against a real API/PostgreSQL with FORCE RLS.

Bootstrap clinic-business-a@example.invalid and clinic-business-b@example.invalid
using --bootstrap-demo first. Run with a fresh API process to avoid consuming the
shared login limiter after another smoke suite. No external Python packages.
"""
import json
import os
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

BASE = os.environ.get("DENTAL_TEST_BASE", "http://127.0.0.1:5000")
PASSWORD = os.environ["DENTAL_BOOTSTRAP_PASSWORD"]


def call(method, path, token=None, data=None):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    raw = None
    if data is not None:
        raw = json.dumps(data).encode()
        headers["Content-Type"] = "application/json"
    try:
        with urlopen(Request(BASE + "/api/v1" + path, data=raw, headers=headers, method=method), timeout=30) as res:
            body = res.read()
            return res.status, json.loads(body) if body else None
    except HTTPError as err:
        body = err.read()
        return err.code, json.loads(body) if body else None


def expect(code, result, label):
    assert result[0] == code, f"{label}: expected {code}, got {result[0]} {result[1]}"
    print("PASS:", label)
    return result[1]


def operation(**fields):
    return {"operationId": str(uuid.uuid4()), **fields}


def login(email):
    return expect(200, call("POST", "/auth/login", data={"email": email, "password": PASSWORD}),
                  "business fixture login")["accessToken"]


a = login("clinic-business-a@example.invalid")
b = login("clinic-business-b@example.invalid")
roles = {}
for role in ("accountant", "reception", "assistant"):
    email = "business-" + role + "@example.invalid"
    expect(201, call("POST", "/staff", a, {
        "name": "Synthetic Business " + role, "email": email, "password": PASSWORD, "role": role,
    }), "provision " + role)
    roles[role] = login(email)
accountant, reception, assistant = (roles[r] for r in ("accountant", "reception", "assistant"))
patient = expect(201, call("POST", "/patients", a,
                         operation(name="SYNTHETIC BUSINESS PATIENT", phone="0000")), "create fixture patient")["id"]
invoice = expect(201, call("POST", "/invoices", accountant,
                         operation(patientId=patient, totalMru=100, description="Synthetic service")), "accountant creates invoice")["id"]
payment_payload = operation(invoiceId=invoice, amountMru=60, method="cash")
payment = expect(201, call("POST", "/payments", reception, payment_payload), "reception records payment")["id"]
expect(200, call("POST", "/payments", reception, payment_payload), "payment retry returns original")
expect(403, call("GET", "/invoices/" + invoice, assistant), "assistant cannot read financial records")
expect(404, call("GET", "/invoices/" + invoice, b), "foreign clinic cannot read invoice")
expect(404, call("GET", "/payments/" + payment + "/receipt", b), "foreign clinic cannot read receipt")
receipt_path = "/payments/" + payment + "/receipt"
receipt = expect(200, call("GET", receipt_path, accountant), "receipt reachable at canonical route")
assert receipt["receiptNumber"] == "RCPT-" + payment.replace("-", "").upper()
assert receipt["currency"] == "MRU" and receipt["amountMru"] == 60
refund_path = "/payments/" + payment + "/refunds"
refund_payload = operation(amountMru=30, reasonCode="billing_correction")
expect(403, call("POST", refund_path, reception, refund_payload), "reception cannot authorize refunds")
expect(404, call("POST", refund_path, b, refund_payload), "foreign clinic cannot refund payment")
refund = expect(201, call("POST", refund_path, accountant, refund_payload), "accountant records partial refund")
repeated = expect(200, call("POST", refund_path, accountant, refund_payload), "refund retries are idempotent")
assert repeated["id"] == refund["id"]
expect(409, call("POST", refund_path, accountant, dict(refund_payload, amountMru=31)), "changed retry payload conflicts")
expect(400, call("POST", refund_path, accountant, operation(amountMru=1, reasonCode="free-text diagnosis")), "refund reason is a controlled financial code")
expect(400, call("POST", refund_path, accountant, operation(amountMru=0.001, reasonCode="patient_request")), "fractional currency refund rejected")
expect(409, call("POST", refund_path, accountant, operation(amountMru=30.01, reasonCode="patient_request")), "cumulative over-refund rejected")
detail = expect(200, call("GET", "/invoices/" + invoice, accountant), "read net invoice totals")
assert (detail["grossPaidMru"], detail["refundedMru"], detail["paidMru"], detail["balanceMru"]) == (60, 30, 30, 70)
listing = expect(200, call("GET", "/invoices", accountant), "invoice directory uses net balances")
listed = next(row for row in listing if row["id"] == invoice)
assert (listed["paidMru"], listed["refundedMru"], listed["balanceMru"]) == (30, 30, 70)

# Two competing refunds each fit individually, but their combined sum cannot fit.
racing = [operation(amountMru=20, reasonCode="patient_request") for _ in range(2)]
with ThreadPoolExecutor(max_workers=2) as pool:
    results = list(pool.map(lambda payload: call("POST", refund_path, accountant, payload), racing))
assert sorted(code for code, _ in results) == [201, 409], results
print("PASS: concurrent refunds cannot exceed the original payment")
expect(201, call("POST", refund_path, accountant, operation(amountMru=10, reasonCode="patient_request")), "refund exact remaining amount")
expect(409, call("POST", refund_path, accountant, operation(amountMru=0.01, reasonCode="patient_request")), "fully refunded payment cannot be refunded again")
expect(201, call("POST", "/payments", accountant, operation(invoiceId=invoice, amountMru=100, method="cash")), "refund reopens invoice balance for repayment")
expect(409, call("POST", "/payments", accountant, operation(invoiceId=invoice, amountMru=1, method="cash")), "net overpayment rejected")
receipt_after = expect(200, call("GET", receipt_path, accountant), "original receipt remains after refund")
assert receipt_after["amountMru"] == receipt["amountMru"] == 60
assert receipt_after["receiptNumber"] == receipt["receiptNumber"]
assert receipt_after["currentPaidMru"] == 100 and receipt_after["currentBalanceMru"] == 0

# Completed treatments are billed once, and billing locks clinical status changes.
plan_path = "/patients/" + patient + "/treatment-plan"
item = expect(201, call("POST", plan_path, a, operation(toothFdi=36, procedureName="Synthetic procedure", feeMru=300)), "create treatment item")
expect(200, call("PUT", "/treatment-plan/" + item["id"] + "/status", a, {"status": "completed", "version": 1}), "complete treatment")
bill_path = "/billing/patients/" + patient + "/treatment-invoices"
bill_payload = operation(treatmentPlanItemIds=[item["id"]])
treatment_invoice = expect(201, call("POST", bill_path, accountant, bill_payload), "bill completed treatment")
expect(200, call("POST", bill_path, accountant, bill_payload), "treatment invoice retry is stable")
expect(409, call("POST", bill_path, accountant, operation(treatmentPlanItemIds=[item["id"]])), "completed treatment cannot be billed twice")
expect(409, call("PUT", "/treatment-plan/" + item["id"] + "/status", a, {"status": "cancelled", "version": 3}), "invoiced treatment is immutable")
expect(404, call("POST", bill_path, b, bill_payload), "foreign clinic cannot bill treatment")
line_details = expect(200, call("GET", "/invoices/" + treatment_invoice["id"], accountant), "invoice contains linked treatment line")
assert len(line_details["lineItems"]) == 1 and line_details["lineItems"][0]["id"] == item["id"]

# Arrival queue and patient waitlist are separate operational workflows.
start = datetime.now(timezone.utc).replace(microsecond=0) + timedelta(days=2)
def appointment_at(when):
    return expect(201, call("POST", "/appointments", reception, operation(
        patientId=patient, startsAt=when.isoformat(), endsAt=(when + timedelta(minutes=30)).isoformat(),
        reason="Synthetic appointment")), "create synthetic appointment")["id"]
appointment = appointment_at(start)
check_in_path = "/appointments/" + appointment + "/check-in"
arrived = expect(200, call("POST", check_in_path, reception), "reception checks patient in")
retry_arrival = expect(200, call("POST", check_in_path, reception), "check-in retry preserves timestamp")
assert arrived["checkedInAt"] == retry_arrival["checkedInAt"]
queue = expect(200, call("GET", "/appointments/queue", reception), "read arrival queue")
assert any(row["id"] == appointment and row["waitMinutes"] >= 0 for row in queue)
assert all(row["id"] != appointment for row in expect(200, call("GET", "/appointments/queue", b), "foreign queue stays separate"))
expect(403, call("POST", "/appointments/" + appointment + "/check-out", assistant), "assistant cannot complete clinician appointment")
expect(200, call("POST", "/appointments/" + appointment + "/check-out", a), "clinician completes checked-in appointment")
assert all(row["id"] != appointment for row in expect(200, call("GET", "/appointments/queue", reception), "completed appointment leaves queue"))
waitlist_payload = operation(patientId=patient, preferredDays=[], preferredTime="any", procedureName="Synthetic procedure", notes="")
entry = expect(201, call("POST", "/waitlist", reception, waitlist_payload), "reception adds patient waitlist entry")
expect(200, call("POST", "/waitlist", reception, waitlist_payload), "waitlist operation retry is stable")
expect(400, call("POST", "/waitlist", reception, dict(waitlist_payload, preferredDays=[None])), "null day rejected safely")
expect(404, call("POST", "/waitlist/" + entry["id"] + "/notify", b), "foreign clinic cannot mark waitlist contact")
notified = expect(200, call("POST", "/waitlist/" + entry["id"] + "/notify", reception), "record staff-confirmed contact")
booked_appointment = appointment_at(start + timedelta(hours=2))
book_path = "/waitlist/" + entry["id"] + "/book"
expect(409, call("POST", book_path, reception, {"appointmentId": booked_appointment, "version": 1}), "waitlist stale version rejected")
expect(200, call("POST", book_path, reception, {"appointmentId": booked_appointment, "version": notified["version"]}), "link matching scheduled appointment")
expect(409, call("POST", "/waitlist/" + entry["id"] + "/cancel", reception), "booked waitlist entry cannot be cancelled independently")

now = datetime.now(timezone.utc)
query = urlencode({"from": (now - timedelta(days=1)).isoformat(), "until": (now + timedelta(days=1)).isoformat()})
report = expect(200, call("GET", "/reports/cash-movements?" + query, accountant), "accountant cash movement report")
assert (report["grossReceivedMru"], report["refundedMru"], report["netReceivedMru"]) == (160, 60, 100)
expect(403, call("GET", "/reports/cash-movements?" + query, reception), "cash report restricted to owner/accountant")
foreign_report = expect(200, call("GET", "/reports/cash-movements?" + query, b), "foreign clinic cash report")
assert foreign_report["grossReceivedMru"] == foreign_report["refundedMru"] == 0
assert "patient" not in json.dumps(report).lower() and "diagnosis" not in json.dumps(report).lower()
print("Business workflows passed against real PostgreSQL with synthetic records.")
