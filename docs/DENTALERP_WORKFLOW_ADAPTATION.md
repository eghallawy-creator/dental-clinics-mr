# DentalERP reference adaptation — clinical flow, appointments, billing

**Status: Draft integration for review; synthetic test data only.**
**Source inspected:** user-supplied `dental-erp.zip` (DentalERP, `abinauv/dental-erp`, MIT License, copyright © 2026 Abinauv Selvaraj).
This is an independently written ASP.NET Core/PostgreSQL adaptation of selected *workflow concepts*, not a copy of the source project's Next.js, Prisma/MySQL or India-specific payment/tax components. Preserve the original MIT license notice if future code is copied.

## Existing functionality retained
- Own-clinic patient/clinical visit/FDI records, treatment plans and medical alerts.
- Tenant-scoped appointment booking/cancellation, staff/chair resources, SERIALIZABLE overlap checks.
- Invoice creation, MRU totals, clinic-specific partial payments and operation UUIDs.
- Flutter UI and PostgreSQL/Finbuckle tenant architecture remain authoritative; RLS is being reviewed separately in PR #31.

## New, narrow additions
- `POST /api/v1/appointments/{id}/check-in`: scheduled → checked_in (booking authorization).
- `POST /api/v1/appointments/{id}/check-out`: checked_in → completed (medical_write authorization).
- Each operation requires ownership of the appointment by the authenticated clinic; retries of the same completed transition return `repeated=true`; invalid transitions return HTTP 409. Version concurrency tokens and metadata-only audit are kept.
- Prevent cancellation after arrival or completion. Keep active checked-in appointments blocking overlapping patient/dentist/chair bookings.
- `GET /api/v1/invoices/{id}` (billing role) returns clinic-scoped invoice, payment amounts/methods, paid and outstanding MRU balances. It contains no clinical notes.

## Explicitly not complete
- No visit-to-appointment or invoice-to-treatment linkage; checkout is an operational status, **not a documented medical procedure**.
- No offline medical data, synchronization, patient portal, queue/waitlist UI, refund journal, insurance billing, receipts/PDF, payment-gateway handling, tax invoices, SMS reminders or clinical treatment sign-off in this PR.
- No new tables, schema migrations or RLS policies; therefore this draft must still be retested with PR #28/PR #31 before any merge.
- Do not treat the source project's automated test counts or claims as certification.

## Safety and test cases
- Synthetic-only: check-in/out authorized roles; cross-clinic returns 404; duplicate commands are idempotent; cancellation after arrival/checkout fails.
- Checked-in appointment still blocks overlapping bookings. Adjacent and cancelled slots remain valid per existing policies.
- Billing details must return 404 to a different clinic and return exact remaining MRU balance after partial payment.
- Run `dotnet test backend/Dental.Api.Tests` and the synthetic PostgreSQL `scripts/smoke_api.py` in CI. A green CI result is not a production/clinical approval.

## Integration policy
- Draft PR against `main`; do not auto-merge.
- Independent review for tenant separation, authorization, RLS integration and legal compliance before any real patient use.
