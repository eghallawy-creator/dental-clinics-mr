# API v1 — Engineering prototype

Local URL: http://localhost:5000 (configure ASPNETCORE_URLS). No anonymous patient or billing routes.

Login with POST /api/v1/auth/login:
{"email":"owner@example.invalid","password":"<demo-password>"}
Copy accessToken to Authorization: Bearer <token> for subsequent requests.

- GET /health
- GET /api/v1/me
- GET/POST /api/v1/patients
- GET/PUT /api/v1/patients/{patientId}
- GET /api/v1/patients/{patientId}/visits
- POST /api/v1/visits
- GET/POST /api/v1/appointments
- GET/POST /api/v1/invoices
- POST /api/v1/payments

Patient creation requires operationId (UUID), name and optional phone. A repeated operationId returns the existing patient. Patient updates require version. Medical notes are appended to visits, never sent to reception by the visits endpoint.

Appointments require patientId, startsAt, endsAt (ISO timestamps), and optional reason. Invoices require patientId, totalMru (decimal) and description. Payments require invoiceId, amountMru, operationId, and method: cash, bankily, masrvi or bank_transfer.

## Patient arrival and invoice details (synthetic draft)

- POST /api/v1/appointments/{id}/check-in — booking role, scheduled → checked_in.
- POST /api/v1/appointments/{id}/check-out — clinician/owner, checked_in → completed.
- Repeat of the already-applied transition returns HTTP 200 with `repeated=true`. Invalid transitions, including cancel-after-arrival, return HTTP 409; cross-clinic appointment IDs return HTTP 404.
- A checked-in appointment continues to reserve the patient, dentist and chair for overlap checks. Check-out is not a substitute for creating the clinical visit note through POST /api/v1/visits.
- GET /api/v1/invoices/{id} — billing role, returns invoice total, partial payment amounts/methods, amount paid, remaining MRU balance. No clinical data is returned. Cross-clinic invoice IDs return HTTP 404.

See docs/DENTALERP_WORKFLOW_ADAPTATION.md for scope and tests.

Inter-clinic records, consent and device sync endpoints are NOT implemented.

## Medical file storage (development prototype)

These endpoints are clinic- and patient-scoped. The backend alone talks to SeaweedFS; clients never receive S3 credentials, bucket names, object keys or presigned URLs.

- `POST /api/v1/patients/{patientId}/medical-files` — raw binary request body; required headers: `X-Operation-Id` (GUID) and `X-File-Name`. The `Content-Type` must match the detected file signature. Maximum size is 64 MiB. Allowed formats: PNG, JPEG, PDF and DICOM.
- `GET /api/v1/patients/{patientId}/medical-files` — returns up to 100 metadata records; never returns the object key.
- `GET /api/v1/patients/{patientId}/medical-files/{fileId}` — downloads a file only after clinic/patient authorization and stored length/SHA-256 verification.

Uploads are scanned by ClamAV before S3 persistence. An infected file returns `422`; scanner timeout, invalid verdict or service outage returns `503`. The API requests and verifies SSE-S3 AES256 for object writes and reads. List/upload/download responses use `no-store`; file downloads also use `nosniff`.

HTTPS is required outside Development. Development HTTP is accepted only when both the Host and remote peer are loopback. This API is a synthetic-data prototype; do not upload real patient files until the production gates in `docs/SEAWEEDFS_MEDICAL_STORAGE.md` are closed.
