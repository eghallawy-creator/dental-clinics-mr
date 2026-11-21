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

Inter-clinic records, consent and device sync endpoints are NOT implemented.
