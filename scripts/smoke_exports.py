#!/usr/bin/env python3
"""Real HTTP/PostgreSQL Phase-6 report smoke using synthetic patients only.

Run only against a disposable development database with the two existing
clinic-business-* synthetic owner fixtures. Does not print tokens or patient data.
"""
import io
import json
import os
import uuid
import zipfile
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from xml.etree import ElementTree

BASE = os.environ.get("DENTAL_TEST_BASE", "http://127.0.0.1:5000").rstrip("/")
PASSWORD = os.environ["DENTAL_BOOTSTRAP_PASSWORD"]
NS = {"s": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}


def call(method, path, token=None, payload=None):
    headers = {}
    if token:
        headers["Authorization"] = "Bearer " + token
    data = None
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        headers["Content-Type"] = "application/json"
    request = Request(BASE + "/api/v1" + path, data=data,
                      headers=headers, method=method)
    try:
        with urlopen(request, timeout=35) as response:
            return response.status, response.headers, response.read()
    except HTTPError as error:
        return error.code, error.headers, error.read()


def expect(code, response, description):
    actual, _, content = response
    assert code == actual, (
        f"{description}: expected HTTP {code}, got {actual}; "
        + content[:300].decode("utf-8", errors="replace")
    )
    print("PASS:", description)
    return response


def json_body(response):
    return json.loads(response[2])


def login(email):
    reply = expect(200, call("POST", "/auth/login", payload={
        "email": email, "password": PASSWORD,
    }), "synthetic owner login")
    return json_body(reply)["accessToken"]


def workbook_invoice_rows(response):
    data = response[2]
    assert response[1].get_content_type() == (
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    )
    assert data[:2] == b"PK", "xlsx must be a ZIP archive, not disguised CSV"
    with zipfile.ZipFile(io.BytesIO(data)) as book:
        assert "[Content_Types].xml" in book.namelist()
        assert "xl/workbook.xml" in book.namelist()
        assert not any("externalLink" in x or x.endswith(".bin")
                       for x in book.namelist())
        sheet = ElementTree.fromstring(book.read("xl/worksheets/sheet1.xml"))
        assert not sheet.findall(".//s:f", NS), "formulas must not be exported"
        rows = sheet.findall(".//s:row", NS)[1:]
        result = {}
        for row in rows:
            cells = {cell.get("r"): cell for cell in row.findall("s:c", NS)}
            n = row.get("r")
            invoice_id = cells["A" + n].find("s:is/s:t", NS).text
            def money(letter):
                return cells[letter + n].find("s:v", NS).text
            result[invoice_id] = (money("B"), money("C"), money("D"))
        return result, ElementTree.tostring(sheet, encoding="utf-8")


a = login("clinic-business-a@example.invalid")
b = login("clinic-business-b@example.invalid")
patient_label = "SYNTHETIC EXPORT PATIENT"
patient = json_body(expect(201, call("POST", "/patients", a, {
    "operationId": str(uuid.uuid4()), "name": patient_label, "phone": "000",
}), "patient registered in own clinic"))["id"]
# One connected patient journey: registration -> appointment -> examination ->
# completed FDI treatment -> server-priced invoice -> payment -> refund -> Excel.
from datetime import datetime, timedelta, timezone
starts_at = datetime.now(timezone.utc).replace(microsecond=0) + timedelta(days=3)
appointment = json_body(expect(201, call("POST", "/appointments", a, {
    "operationId": str(uuid.uuid4()),
    "patientId": patient,
    "startsAt": starts_at.isoformat(),
    "endsAt": (starts_at + timedelta(minutes=30)).isoformat(),
    "reason": "Synthetic visit, no medical data",
}), "actual patient appointment booked"))["id"]
expect(200, call("POST", "/appointments/" + appointment + "/check-in", a),
       "patient arrives for appointment")
expect(200, call("POST", "/appointments/" + appointment + "/check-out", a),
       "clinician completes appointment")
expect(201, call("POST", "/visits", a, {
    "patientId": patient, "toothFdi": 36, "note": "SYNTHETIC DEMO NOTE",
}), "clinician saved an actual visit")
expect(200, call("GET", "/patients/" + patient + "/visits", a),
       "clinic can retrieve the examination")
expect(404, call("GET", "/patients/" + patient + "/visits", b),
       "other clinic cannot retrieve examination")
plan_path = "/patients/" + patient + "/treatment-plan"
item = json_body(expect(201, call("POST", plan_path, a, {
    "operationId": str(uuid.uuid4()), "toothFdi": 36,
    "procedureName": "Synthetic procedure", "feeMru": 99.95,
}), "clinician added a real priced treatment"))["id"]
expect(200, call("PUT", "/treatment-plan/" + item + "/status", a,
                 {"status": "completed", "version": 1}),
       "clinician completed treatment before invoicing")
invoice_path = "/billing/patients/" + patient + "/treatment-invoices"
invoice_payload = {"operationId": str(uuid.uuid4()), "treatmentPlanItemIds": [item]}
invoice = json_body(expect(201, call("POST", invoice_path, a, invoice_payload),
                           "server computed real treatment invoice"))["id"]
assert json_body(expect(200, call("POST", invoice_path, a, invoice_payload),
                        "lost-response treatment invoice retry"))["id"] == invoice
expect(409, call("POST", invoice_path, a, {
    "operationId": str(uuid.uuid4()), "treatmentPlanItemIds": [item],
}), "clinical treatment cannot be billed twice")
expect(404, call("GET", "/invoices/" + invoice, b),
       "other clinic cannot read patient invoice")

payment = json_body(expect(201, call("POST", "/payments", a, {
    "operationId": str(uuid.uuid4()), "invoiceId": invoice,
    "amountMru": 30, "method": "cash",
}), "actual payment committed"))["id"]
expect(201, call("POST", "/payments/" + payment + "/refunds", a, {
    "operationId": str(uuid.uuid4()), "amountMru": 9.50,
    "reasonCode": "billing_correction",
}), "actual authorized refund committed")

expect(401, call("GET", "/reports/invoices.xlsx"), "anonymous workbook access denied")
mine = expect(200, call("GET", "/reports/invoices.xlsx", a),
              "own-clinic Excel invoice workbook downloaded")
rows, xml_content = workbook_invoice_rows(mine)
assert rows[invoice] == ("99.95", "20.50", "79.45"), rows.get(invoice)
assert patient_label.encode("utf-8") not in xml_content
assert b"HYPERLINK" not in xml_content
print("PASS: workbook financial totals reflect refunds; no patient or untrusted formula text")

theirs = expect(200, call("GET", "/reports/invoices.xlsx", b),
                "other-clinic workbook downloaded")
other_rows, other_xml = workbook_invoice_rows(theirs)
assert invoice not in other_rows
assert patient_label.encode("utf-8") not in other_xml
print("PASS: real PostgreSQL API Excel export enforces tenant isolation")
