# Essential priorities — Dental Clinics MR

## P0: Required before real patient records
1. Implement encrypted per-user/clinic local medical data using SQLCipher, secure key storage and offline authorization leases.
2. Connect a PowerSync service (or audited custom sync engine) to PostgreSQL using tenant-scoped tokens, strict read/write rules, idempotent queues, conflict resolution and device revocation. The existing SDK is tested for fake data only.
3. Verify all patient history, FDI chart, treatments, visits and billing workflows with dentists and trained staff.
4. Enforce deep database isolation (PostgreSQL RLS), access audits, security testing, encrypted backups and real restore drills.
5. Obtain relevant Mauritanian medical data/privacy clearances, particularly before inter-clinic data sharing or foreign hosting.
6. Create reviewed EF migrations; never rely on development EnsureCreated for persistent databases.

## P1: Clinical and financial completeness
- Charting: deciduous teeth, periodontal measurements, allergies, drugs, prescriptions, treatment consent, signatures.
- Accountant: immutable journal, refunds, reconciliation, cashbox and receipts.
- Referral sharing: verified identity, explicit patient consent, purpose-limited FHIR data and access audit.
- Clinic supplies, vendor purchasing, consumables, radiographs and exportable PDFs.

## P2: Optional advanced modules
- OHIF/Orthanc DICOM imaging, only where clinics have compatible imaging machines and secure image workflows.
- ERPNext-inspired reporting and stock features as original new code, not wholesale GPL code copying.
- AI-based medical diagnosis is intentionally excluded.

## Actual external runtime code, NOT just names
- React Advanced Odontogram MIT in apps/odontogram_web.
- Drift MIT in apps/clinic_app/lib/offline_demo_db.dart.
- PowerSync Apache-2.0 in apps/clinic_app/lib/powersync_lab.dart (FAKE local-only).
- Firely SDK BSD-3-Clause in backend/Dental.Api/FhirPreviewEndpoints.cs (development-only).
- Apexo/OpenEMR/ERPNext GPL sources were not copied to a potentially commercial proprietary product.

## Current deliverables
- Prototype booking, invoice, payment Flutter dialogs with server operation UUID retry safety.
- Billing-scoped ID/name directory, online account revocation and tenant boundary tests.
- Synthetic offline storage lab, not encrypted clinical sync.
- No real patient data, no automatic merge, no clinical release.
