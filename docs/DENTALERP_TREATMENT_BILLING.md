# DentalERP reference adaptation: treatment billing and receipts

## Source attribution
The workflow comparison is based on the user-supplied `dental-erp.zip` snapshot of `abinauv/dental-erp`, distributed under the MIT License (copyright 2026 Abinauv Selvaraj). This implementation is an original ASP.NET Core / Flutter adaptation of workflow concepts. No Next.js, Prisma, MySQL, India GST, Razorpay, PhonePe or Paytm runtime code was copied or adopted. If any upstream code is copied in a future change, preserve its MIT notice and review the exact file provenance.

## Added workflow
1. A dentist/owner records a treatment plan item and updates its status through the existing versioned endpoint.
2. Only items with status `completed` and no invoice link are exposed to billing users.
3. An authorized billing user selects 1–25 completed items for one patient.
4. The server calculates the total from persisted `FeeMru` values, creates one invoice and links all selected items inside one SERIALIZABLE transaction.
5. Each treatment item is locked from later status edits once billed. A tenant-aware composite foreign key prevents an item in one clinic from referencing an invoice in another.
6. Invoice detail shows its treatment lines and payment history. Each payment can be opened as a stable, read-only receipt using the full payment UUID as its reference.
7. Check-in/check-out persist arrival and departure timestamps. The booking-role waiting-room queue lists only currently checked-in patients, ordered by arrival, with a calculated wait duration where the timestamp exists.

## Security boundaries
- Uses existing RLS-protected `TreatmentPlanItems`, `Invoices` and `Payments` relations; no new tenant-owned table is added.
- All API reads/writes explicitly scope both clinic and patient. Billing endpoints expose procedure label, FDI tooth and price only, not clinical notes, diagnoses, alerts or images.
- The DB composite FK binds `ClinicId` with `InvoiceId`; application-only validation is not the sole tenant-integrity control.
- Idempotency keys are bound to the exact selected item set. Concurrent or stale item updates fail closed with HTTP 409.
- Payment receipts are derived from immutable payment rows; no receipt number sequence or client-controlled total is trusted.

## Country adaptation
- Currency remains MRU (MRU is redenominated MRO at 10:1 where legacy values are encountered; this feature accepts only current MRU values).
- No Indian GST, CGST/SGST, UPI, Indian phone validation, Indian gateway or promotional SMS rule is imported.
- Existing local payment methods remain unchanged.

## Not yet implemented
- Full double-entry accounting, fiscal numbering approval and general-ledger reconciliation. Partial payment refunds are now implemented as append-only entries; see `BUSINESS_WORKFLOW_READINESS.md`.
- PDF/print receipt layout and cashier drawer reconciliation.
- SMS reminders and notification automation. The integrated persistent appointment waitlist is separate from the arrival queue; its notify action records staff-confirmed contact and sends no message.
- Insurance policies, pre-authorization and claims.
- Production approval, existing-database migration rehearsal, live backup/restore and real-device clinical acceptance. Consult the integration verification report for the EF baseline and RLS checks actually executed.

## Validation required
- Backend unit tests and synthetic PostgreSQL API smoke, including queue entry on check-in, removal on check-out and clinic isolation.
- Two-clinic read/write and FK isolation, including a direct database cross-tenant FK attempt.
- Concurrent invoice creation with the same item set and operation UUID.
- Migration rehearsal on a clean and an existing PostgreSQL 17 database.
- No real patient data, no production deployment and no store release in this PR.
