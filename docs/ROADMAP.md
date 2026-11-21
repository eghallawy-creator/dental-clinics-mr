# Delivery roadmap

[x] Private GitHub project
[x] Backend structure: .NET 10 + PostgreSQL
[x] Development bootstrap + JWT + basic role restrictions
[x] Clinic-scoped patient, visit, appointment and invoice APIs
[x] Initial duplicate-operation protection for patient creation and payments
[x] Arabic RTL Flutter demo with local SQLite synthetic patient list
[x] Backend build CI workflow (verification pending)

[ ] Run and verify builds on real device and .NET SDK
[ ] Generate Flutter native platform folders and signing setup
[ ] Test migrations in PostgreSQL; replace Development EnsureCreated
[ ] Complete staff management / enforce maximum five accounts
[ ] Auth security hardening, MFA, session/device revocation
[ ] Encrypt clinical local storage (SQLCipher) and implement sync protocol
[ ] Clinical history/allergy and odontogram FDI interaction
[ ] Appointment editing and clash detection
[ ] Accounting ledger, refunds, debts, tax and detailed reports
[ ] Inventory and supplier management
[ ] Medical document uploads, storage, and access control
[ ] Full automated tests, RLS, vulnerability review, backup and restore
[ ] Mauritanian data-protection compliance and pilot authorization
[ ] Consent-bound cross-clinic exchange and verified patient matching
[ ] 3–5-clinic pilot, then phased scale to 200 clinics

No real patient records until all applicable release gates pass.
