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

Inter-clinic records and consent workflows are NOT implemented. Device registration, offline leases, PowerSync token issuance and sync-upload endpoints are available in the synthetic development workflow; production deployment and acceptance testing remain pending.


## Patient arrival and invoice details (synthetic draft)

- POST /api/v1/appointments/{id}/check-in — booking role, scheduled → checked_in.
- POST /api/v1/appointments/{id}/check-out — clinician/owner, checked_in → completed.
- Repeat of the already-applied transition returns HTTP 200 with `repeated=true`. Invalid transitions, including cancel-after-arrival, return HTTP 409; cross-clinic appointment IDs return HTTP 404.
- A checked-in appointment continues to reserve the patient, dentist and chair for overlap checks. Check-out is not a substitute for creating the clinical visit note through POST /api/v1/visits.
- GET /api/v1/invoices/{id} — billing role, returns invoice total, partial payment amounts/methods, amount paid, remaining MRU balance. No clinical data is returned. Cross-clinic invoice IDs return HTTP 404.

See docs/DENTALERP_WORKFLOW_ADAPTATION.md for scope and tests.

Inter-clinic records, consent and device sync endpoints are NOT implemented.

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


## Medication requests — synthetic draft

- POST /api/v1/patients/{patientId}/medication-requests — create a clinic-scoped draft request. Requires a medical-write role and an operationId for idempotency.
- GET /api/v1/patients/{patientId}/medication-requests — list requests for a patient in the caller's clinic.
- POST /api/v1/medication-requests/{id}/sign — the assigned prescriber signs the draft using the expected version; successful signing changes status to active.
- POST /api/v1/medication-requests/{id}/cancel — cancel an active request with a reason and expected version.
- GET /api/v1/medication-requests/{id}/print-data — return a minimal, clinic-scoped prescription print projection; cancelled requests cannot be printed as active.

The first implementation is a structured medication-request lifecycle slice with same-clinic patient/prescriber foreign keys, idempotency, optimistic concurrency and restricted lifecycle-column updates. It is not a complete e-prescribing or medication-safety system: allergy/interaction screening, dose-range validation, controlled-drug rules, pharmacy transmission/dispensing, inventory/lot tracking, insurance, consent and clinical approval workflows are not implemented. Use synthetic fixtures only; do not issue real prescriptions from this draft.
