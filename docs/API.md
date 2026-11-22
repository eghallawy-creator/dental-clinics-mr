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

Medication requests are clinic-scoped. Creation produces a draft; only the authenticated prescriber can sign it. Cancellation requires a reason and is versioned. The print-data projection is available only for active prescriptions and excludes diagnosis and clinical notes. It is not a legally qualified electronic signature or a generated PDF.

The API does not dispense medication or decrement inventory; that must be atomic with the future stock-batch ledger. Patient consent, insurer prior authorization and internal approval queues are separate workflows and are not implemented by this prescription slice. Device registration, offline leases, PowerSync token issuance and sync-upload endpoints are available in the synthetic development workflow; production deployment and acceptance testing remain pending.


## Patient arrival and invoice details (synthetic draft)

- POST /api/v1/appointments/{id}/check-in — booking role, scheduled → checked_in.
- POST /api/v1/appointments/{id}/check-out — clinician/owner, checked_in → completed.
- Repeat of the already-applied transition returns HTTP 200 with `repeated=true`. Invalid transitions, including cancel-after-arrival, return HTTP 409; cross-clinic appointment IDs return HTTP 404.
- A checked-in appointment continues to reserve the patient, dentist and chair for overlap checks. Check-out is not a substitute for creating the clinical visit note through POST /api/v1/visits.
- GET /api/v1/invoices/{id} — billing role, returns invoice total, partial payment amounts/methods, amount paid, remaining MRU balance. No clinical data is returned. Cross-clinic invoice IDs return HTTP 404.

See docs/DENTALERP_WORKFLOW_ADAPTATION.md for scope and tests.

Patient consent and insurer prior authorization remain unimplemented; device registration, offline leases, PowerSync token issuance and sync-upload endpoints are available in the synthetic development workflow.

## Platform Super Admin (separate role)

Platform login: POST /api/v1/platform/auth/login with the platform-admin email and password. Use its accessToken as a Bearer token. GET /api/v1/me returns the platform identity when the token role is platform_admin.

Metadata-only control-plane routes (all require platform_admin):

- GET /api/v1/platform/overview
- GET /api/v1/platform/clinics?status=all&limit=100
- POST /api/v1/platform/clinics — create a clinic and its first owner in one serializable transaction. Body: { "name": "Clinic", "ownerName": "Owner", "ownerEmail": "owner@example.mr", "ownerPassword": "at-least-12-characters" }.
- POST /api/v1/platform/clinics/{clinicId}/suspend and /reactivate — body requires a reason of 5–300 characters.
- GET /api/v1/platform/plans
- POST /api/v1/platform/plans — body: { "code": "starter", "name": "Starter", "description": "Optional", "monthlyPriceMru": 250.00, "maxUsers": 5 }.
- PUT /api/v1/platform/plans/{planId} — update the catalogue fields and active flag.
- GET /api/v1/platform/subscriptions?limit=100
- PUT /api/v1/platform/clinics/{clinicId}/subscription — body: { "planId": "UUID", "status": "active", "startsAt": "2026-11-22T00:00:00Z" }. Trial assignment uses status=trial and requires trialEndsAt after startsAt.
- POST /api/v1/platform/subscriptions/{subscriptionId}/cancel — body requires a reason of 5–300 characters.
- GET /api/v1/platform/audit?limit=100

All prices and subscription snapshots are in MRU. Updating a plan affects future assignments only; existing subscriptions retain the assigned monthly price and account limit. Cancelling a subscription preserves its history and existing staff accounts, while reducing the clinic's account limit for new provisioning to one (owner-only fallback).

Important: this is manual subscription administration only. There is no payment gateway, card collection, recurring charge, invoice, tax, proration, refund, automated renewal or automatic expiry processing. Clinic provisioning creates an owner password hash but does not send an email; the platform operator must deliver the initial password through a secure out-of-band channel. Password reset and first-login password-change flows remain future work.

The platform role is not a clinic role and cannot use patient or clinical endpoints. Platform responses expose clinic directory metadata and aggregate active-account counts only; they do not return patient records, clinical notes, odontograms, images, invoices or payments.
