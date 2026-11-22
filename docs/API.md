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

## Treatment-plan billing and receipts (synthetic draft)

- GET `/api/v1/billing/patients/{patientId}/billable-treatment-items` — billing role; returns only completed, not-yet-invoiced treatment item IDs, FDI tooth, procedure name and MRU fee. It does not return clinical notes or diagnoses.
- POST `/api/v1/billing/patients/{patientId}/treatment-invoices` — billing role; body: `{ "operationId": "<uuid>", "treatmentPlanItemIds": ["<uuid>"] }`. Accepts 1–25 unique completed and unbilled items for the same clinic and patient. The invoice total is calculated server-side from stored plan fees; client totals are never trusted.
- A treatment item can be invoiced once. Billed plan items are locked against status changes. Same operation UUID + same item set is idempotent; a changed item set returns HTTP 409.
- GET `/api/v1/invoices/{id}` now includes `lineItems` for treatment-plan items, in addition to payment history and outstanding MRU balance.
- GET `/api/v1/payments/{id}/receipt` — billing role; returns a stable read-only receipt reference, payment date/method/amount, patient and invoice totals, plus the current paid and outstanding balances (not a historical balance snapshot). The receipt reference is `RCPT-` + the full payment UUID.

The additive migration `infra/migrations/20261122_treatment_invoice_linkage.sql` adds columns to existing RLS-protected tables and a composite `(ClinicId, InvoiceId)` foreign key. It creates no new tenant-owned table. Production migration application remains blocked until the migration baseline, RLS stack, backup and restore gates are approved.

## Waiting-room queue

- GET `/api/v1/appointments/queue` — booking role; returns the current clinic's `checked_in` appointments ordered by arrival time, with patient name, dentist/chair labels and wait duration. It returns no clinical notes, diagnoses, alerts or images. A legacy checked-in row without an arrival timestamp is included with a null `waitMinutes` value.
- Check-in now persists `CheckedInAt`; check-out persists `CheckedOutAt`. Repeated transitions return the original timestamps.
- `infra/migrations/20261122_appointment_queue_timestamps.sql` adds two nullable columns and a queue index to the existing RLS-protected `Appointments` table; it creates no new tenant-owned table.
