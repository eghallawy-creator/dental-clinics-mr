"""Development-only API smoke tests. Fake patient data only."""
import json
import os
import uuid
from urllib import request, error

BASE = os.environ.get("DENTAL_TEST_API", "http://127.0.0.1:5000")
COUNT = 0

def call(method, path, data=None, token=None, expected=200):
    global COUNT
    headers = {"Accept": "application/json"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    if token is not None:
        headers["Authorization"] = "Bearer " + token
    req = request.Request(
        BASE + path,
        data=json.dumps(data).encode() if data is not None else None,
        method=method, headers=headers
    )
    try:
        with request.urlopen(req, timeout=10) as response:
            status, body = response.status, response.read().decode()
    except error.HTTPError as failure:
        status, body = failure.code, failure.read().decode()
    assert status == expected, (
        method + " " + path + " expected " + str(expected)
        + " but received " + str(status) + ": " + body[:800]
    )
    COUNT += 1
    try:
        return json.loads(body) if body else {}
    except ValueError:
        return {"raw": body}

def login(email, password):
    return call("POST", "/api/v1/auth/login", {
        "email": email, "password": password
    })["accessToken"]

def new_uuid():
    return str(uuid.uuid4())

def main():
    print("API integration tests: synthetic development data only")
    call("GET", "/health")
    call("GET", "/api/v1/patients", expected=401)
    call("POST", "/api/v1/auth/login",
         {"email": "wrong@example.invalid", "password": "incorrect"},
         expected=401)
    owner_a = login(os.environ["DENTAL_BOOTSTRAP_EMAIL"],
                    os.environ["DENTAL_BOOTSTRAP_PASSWORD"])
    owner_b = login(os.environ["DENTAL_BOOTSTRAP_EMAIL_2"],
                    os.environ["DENTAL_BOOTSTRAP_PASSWORD_2"])

    me_a = call("GET", "/api/v1/me", token=owner_a)
    me_b = call("GET", "/api/v1/me", token=owner_b)
    assert me_a["clinicId"] != me_b["clinicId"], "Tenants must be distinct"

    op = new_uuid()
    patient = {"operationId": op, "name": "FAKE PATIENT ONE", "phone": "0000"}
    created = call("POST", "/api/v1/patients", patient, owner_a, 201)
    pid = created["id"]
    duplicated = call("POST", "/api/v1/patients", patient, owner_a, 200)
    assert duplicated["id"] == pid and duplicated["repeated"] is True

    # No other clinic should discover or fetch clinic A's clinical records.
    other_list = call("GET", "/api/v1/patients", token=owner_b)
    assert not any(row["id"] == pid for row in other_list)
    call("GET", "/api/v1/patients/" + pid, token=owner_b, expected=404)
    call("GET", "/api/v1/patients/" + pid + "/visits", token=owner_b, expected=404)
    call("GET", "/api/v1/patients/" + pid, token=owner_a)

    call("POST", "/api/v1/visits", {
        "patientId": pid, "toothFdi": 99, "note": "fake note"
    }, owner_a, 400)
    call("POST", "/api/v1/visits", {
        "patientId": pid, "toothFdi": 36, "note": "synthetic visit"
    }, owner_a, 201)
    call("GET", "/api/v1/patients/" + pid + "/visits", token=owner_a)

    invoice = call("POST", "/api/v1/invoices", {
        "patientId": pid, "totalMru": 300, "description": "FAKE INVOICE"
    }, owner_a, 201)
    payment = {"invoiceId": invoice["id"], "operationId": new_uuid(),
               "amountMru": 100, "method": "cash"}
    paid = call("POST", "/api/v1/payments", payment, owner_a, 201)
    repeated = call("POST", "/api/v1/payments", payment, owner_a, 200)
    assert repeated["id"] == paid["id"]
    call("POST", "/api/v1/payments", {
        "invoiceId": invoice["id"], "operationId": new_uuid(),
        "amountMru": 250, "method": "cash"
    }, owner_a, 409)
    call("POST", "/api/v1/invoices", {
        "patientId": pid, "totalMru": 50, "description": "invalid other clinic"
    }, owner_b, 404)

    # Owner plus four new staff = five active accounts; the next must be rejected.
    staff_ids = []
    for i in range(4):
        person = call("POST", "/api/v1/staff", {
            "name": "TEST STAFF " + str(i),
            "email": "staff" + str(i) + "@example.invalid",
            "password": "LocalDemoOnlyPassword_456",
            "role": "reception" if i == 0 else "assistant"
        }, owner_a, 201)
        staff_ids.append(person["id"])
    call("POST", "/api/v1/staff", {
        "name": "TOO MANY", "email": "fifth@example.invalid",
        "password": "LocalDemoOnlyPassword_456", "role": "dentist"
    }, owner_a, 409)
    staff = call("GET", "/api/v1/staff", token=owner_a)
    assert len([row for row in staff if row["active"]]) == 5

    receptionist = login("staff0@example.invalid", "LocalDemoOnlyPassword_456")
    call("GET", "/api/v1/patients", token=receptionist)
    call("GET", "/api/v1/patients/" + pid + "/visits", token=receptionist, expected=403)
    call("GET", "/api/v1/staff", token=receptionist, expected=403)
    call("POST", "/api/v1/staff/" + staff_ids[0] + "/deactivate",
         token=owner_a, expected=204)
    call("GET", "/api/v1/patients", token=receptionist, expected=401)
    print("PASS: " + str(COUNT) + " HTTP assertions incl. tenant isolation, roles, 5-account cap, deactivation, FDI, payment idempotency")

if __name__ == "__main__":
    main()
