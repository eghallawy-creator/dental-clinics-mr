# Database migrations

The project currently uses a Development-only `EnsureCreated` bootstrap and does
not yet have a production EF Core migration baseline.

`20261121_platform_admin_control_plane.sql` is an additive schema draft for the
platform-admin control plane. Review it together with the current PostgreSQL schema,
take and verify a backup, and apply it only through a controlled migration process.
Do not execute it against production until the migration baseline, rollback plan,
schema-drift checks and restore rehearsal are approved.

## 20261122 treatment invoice linkage

`20261122_treatment_invoice_linkage.sql` is additive and operates only on the existing `TreatmentPlanItems`, `Invoices` and `Payments` relations. It adds invoice/billed-at columns to treatment items, a payment creation timestamp for stable receipts, and a composite tenant-aware foreign key from `TreatmentPlanItems(ClinicId, InvoiceId)` to `Invoices(ClinicId, Id)`. It creates no new tenant-owned relation, so the current RLS protected-table registry is unchanged.

Apply only after the application schema baseline exists. The migration validates the new FK and billing-state check constraint. Do not drop the added columns after invoices have been issued from treatment plans; rollback should revert application behavior while retaining the additive data until a separately reviewed financial-data migration is approved. Production use still requires a rehearsed migration on clean and existing PostgreSQL 17 databases, a verified backup/restore and the final RLS gate.

## 20261122 appointment queue timestamps

`20261122_appointment_queue_timestamps.sql` adds nullable check-in/check-out timestamps and an index to the existing `Appointments` table. It adds no tenant-owned table and does not change the RLS policy registry. Existing checked-in appointments with no timestamp remain visible in the queue, but their historical wait duration is unknown and is returned as null. Production use still requires the approved schema baseline, RLS integration, backup and restore rehearsal.
