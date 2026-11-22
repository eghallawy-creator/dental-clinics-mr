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


## Phase 6 — treatment billing, payment receipts and waiting-room queue

All paths below are relative to `/api/v1`. They run inside the authenticated clinic RLS transaction filter; tenant identity is taken only from the signed token.

### Treatment billing

- `GET /billing/patients/{patientId}/billable-treatment-items` — billing-only list of completed, not-yet-invoiced procedures. It returns procedure label, FDI tooth, fee and status only; it excludes diagnoses, clinical notes, allergies and images.
- `POST /billing/patients/{patientId}/treatment-invoices` — creates one invoice from 1–25 unique completed treatment-plan item IDs. The operation UUID is idempotent and bound to the exact patient and exact item set. The operation runs at SERIALIZABLE isolation; the invoice and item linkage commit or roll back together. A billed treatment item cannot be billed again or edited.
- `GET /invoices/{id}` — billing detail with treatment line items, payment rows, paid amount and current balance.
- `GET /invoices/{id}/print-data` — read-only A4 invoice projection. It is explicitly marked `provisional_tax_configuration_required`; do not treat it as a tax-compliant final invoice until clinic legal identity, approved invoice numbering, tax rules and PCM account mappings are configured.
- `GET /payments/{id}/receipt` — stable receipt projection using a UUID-derived receipt reference. The current balance is labeled as current, not as a historical balance-at-payment snapshot.

### Payment methods

The API accepts the following normalized method codes: `cash`, `bankily`, `masrvi`, `sedad`, `bimbank`, `bci_pay`, `amanty`, and `bank_transfer`. These record how a payment was received; they do not yet represent a reconciled bank/wallet account, settlement, fee or bank statement.

### Appointment arrival and queue

- `POST /appointments/{id}/check-in` — booking staff record patient arrival and set `CheckedInAt`.
- `GET /appointments/queue` — clinic-scoped live waiting-room queue, ordered by arrival. It returns patient name, appointment start, arrival timestamp, dentist/chair labels and wait minutes only; it excludes clinical notes, diagnoses, alerts and images.
- `POST /appointments/{id}/check-out` — clinical staff close the operational appointment and set `CheckedOutAt`. The clinical visit remains a separate record.

Check-in and check-out are state transitions with optimistic concurrency via the appointment version. A repeated transition is an idempotent acknowledgement and does not create another audit event.

### Current boundary

This slice does **not** implement general-ledger journal posting, chart-of-accounts versioning, cash-session close, bank/wallet reconciliation, refunds, supplier/AP, purchase orders, stock movements/valuation, tax calculation or final financial statements. Those require separate balanced, immutable financial subledgers and accountant-approved Mauritanian PCM/tax configuration.


## PCM general ledger foundation

All endpoints below are relative to `/api/v1` and restricted to clinic owners and accountants.

- `GET /finance/accounts`, `POST /finance/accounts`, `PATCH /finance/accounts/{id}/active` — clinic-scoped chart accounts. Each account stores an explicit `PcmVersion`; account codes are not seeded or assumed to be current. Parent accounts must be non-postable and in the same account class.
- `GET /finance/periods`, `POST /finance/periods`, `POST /finance/periods/{id}/close` — non-overlapping fiscal periods. A period cannot close while draft journal entries remain.
- `POST /finance/journal-entries` — creates an immutable-payload draft with an operation UUID and 2–100 MRU lines. Each line must have exactly one positive debit or credit; total debits must equal total credits. The operation UUID is bound to the exact journal payload.
- `POST /finance/journal-entries/{id}/post` — posts only a balanced draft in an open period. PostgreSQL triggers recheck period/date, line totals, active/postable accounts and posting metadata.
- `POST /finance/journal-entries/{id}/reverse` — creates a separate posted reversal. The database verifies that its lines exactly offset the original; the original posted entry and its lines remain immutable.
- `GET /finance/journal-entries`, `GET /finance/journal-entries/{id}` — read-only journal views.
- `GET /finance/reports/trial-balance?periodId=...` — posted debit/credit totals by account and period.
- `GET /finance/reports/profit-loss?from=YYYY-MM-DD&to=YYYY-MM-DD` — preliminary class 6/7 report.
- `GET /finance/reports/balance-sheet-accounts?asOf=YYYY-MM-DD` — preliminary class 1–5 account balances; it does not yet classify assets, liabilities and equity.

The runtime role has column-limited updates on fiscal periods, account activation and journal lifecycle fields. JournalLines are SELECT/INSERT only. FORCE RLS and composite clinic foreign keys protect periods, accounts, entries and lines. Database triggers enforce draft-only entry creation, no overlapping periods, balanced posting, exact reversals, append-only posted lines and period-close rules.

**Accounting boundary:** this is a manual double-entry foundation, not yet an integrated financial system. It does not automatically post invoices or payments, and does not yet include opening balances, approved PCM chart import, posting profiles, cash registers, bank/wallet accounts, bank reconciliation, refunds, supplier/AP, purchasing, inventory/COGS, tax calculations, closing entries or final statutory statements. Account class grouping and PCM-version selection require local accountant approval.
