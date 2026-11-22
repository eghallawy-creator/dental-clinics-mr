# Phase 6 — Clinical and Financial Completion Blueprint

**Status: blueprint and release-gate document. Draft PR #61 now contains the first prescription API slice; it is unmerged and unvalidated because CI runners are not being allocated. No Phase 6 module is complete or production-ready.**
**Data policy: synthetic fixtures only. The repository remains an engineering prototype; do not use real patient data.**

## 1. Objective and dependency order

Complete the clinical-to-cash workflow for independent Mauritanian dental clinics:

Patient → appointment → clinical encounter → treatment plan → patient consent/required authorization → prescription → invoice → payment → cash/bank settlement → general ledger → management reports.

Procurement and inventory form a second controlled cycle:

Reorder request → approval → purchase order → goods receipt → supplier invoice / accounts payable → supplier payment → stock issue/dispense → inventory valuation and cost of goods.

The implementation must preserve:
- one isolated legal/operating tenant per clinic, enforced by PostgreSQL RLS and application authorization;
- MRU as the canonical currency (never silently mix legacy MRO values);
- Arabic RTL and French LTR user interfaces and printable documents;
- idempotent writes, concurrency protection, metadata-only audit, and immutable posted financial records;
- no stock below zero and no direct edits/deletes to posted ledger or stock movements;
- no merge to `main` until CI, PostgreSQL/RLS, migration, backup/restore, and owner approval gates pass.

### Required branch order

1. Review PR #54 (CI Quality Gate) as the proposed single required check. It preserves backend, PostgreSQL, Flutter and Odontogram evidence, but it is not proof of passing tests: its latest run also failed before job steps because no hosted runner was assigned.
2. Restore GitHub Actions runner allocation and obtain inspectable logs for all workflow families. Do not keep rerunning jobs while they fail before `Set up job`.
3. Validate PR #43 and reconcile its security-hardening child PR #53 against the latest RLS head. PR #53 was closed without merge. Do not depend on its stale branch; the current RLS baseline contains the append-only audit migration and applies it in the API-smoke workflow, but that protection must still pass runner-backed tests.
4. Validate PR #31 and integrate the complete RLS stack into `main` only after explicit owner approval.
5. Rebase/reconcile PR #51 and PR #52 onto the approved RLS baseline; preserve their treatment-to-invoice and appointment-queue behavior and resolve any `Models.cs` / `Program.cs` overlap.
6. Reconcile the isolated prescription slice in PR #61 with the approved RLS baseline and PR #51/#52 before merging. PR #61 is currently stacked directly on PR #43's combined RLS head; PR #59 is the current runtime-role/audit hardening child and must be reviewed and integrated before the prescription slice is approved.
7. Build the remaining Phase 6 feature slices on that unified baseline. Do not create production tables outside the RLS registry.

### Current implementation snapshot

- PR #61 (draft, directly stacked on the latest combined RLS branch): tenant-scoped prescription request creation, prescriber signing, cancellation, print-data projection, RLS migration/guard and synthetic API/RLS tests. It is not ready to merge until runner-backed tests pass.
- PR #61 does **not** implement dispensing, patient consent, insurer prior authorization, internal approval queues, drug catalogue/interactions, Flutter prescription screens or a rendered prescription PDF.
- Accounting/GL, cash sessions, bank reconciliation, suppliers, purchasing, inventory batches/valuation, finance reports and printable finance documents remain unimplemented.
- PR #51 and #52 remain separate draft work. PR #53 is closed without merge; PR #54 remains a draft. The observed CI failures occurred before job steps ran, so they are not evidence of application test failures or passes.

## 2. Clinical prescribing and authorizations

### 2.1 Prescription model

Represent one medication per prescription request, following the FHIR R4 MedicationRequest pattern. A multi-drug prescription is a group of independent medication requests, not a single ambiguous free-text blob.

Required data:
- clinic, patient, prescriber and encounter identifiers;
- medication catalogue/code, display name, strength, pharmaceutical form;
- dose, route, frequency/timing, duration, quantity, refills and patient-facing instructions;
- authored date, validity end, priority, substitution permission;
- lifecycle status, version, operation UUID, signature/author metadata;
- optional link to an in-clinic inventory item; external prescriptions must remain supported.

Use a controlled lifecycle (draft → active → on-hold / cancelled / completed / entered-in-error). Record approval state separately from the FHIR medication-request status. A prescription must not become active because a receptionist or cashier changed a status field.

Only an authorized prescriber may create/sign a prescription. Approval of a prescription, where legally or clinically required, must be performed by a different authorized clinician and preserve the approver, timestamp and reason. Do not invent controlled-drug or antibiotic rules: confirm Mauritanian prescribing requirements with the appropriate regulator and clinical reviewer before enforcing drug-specific restrictions.

### 2.2 Dispensing

Model dispensing as a separate event, consistent with FHIR R4 MedicationDispense:
- link the dispense to the prescription and patient;
- record the actual product, batch, quantity, dispenser, date and substitution reason;
- reject dispensing beyond the remaining prescribed quantity/refills;
- decrement clinic stock in the same transaction as the dispense event;
- support partial fills and a remaining quantity;
- do not expose diagnosis or clinical notes to inventory staff.

### 2.3 Patient consent and internal approvals are different

Patient consent is not the same thing as staff approval. Keep them as separate workflows:
- patient consent: treatment/procedure, risks, alternatives, language, signer/guardian authority, timestamp, document version, withdrawal/revocation;
- internal approval: discount above threshold, refund, purchase order, stock adjustment, write-off or exceptional expense.

For approvals, use a request/decision record with a target type and ID, requested-by, approver, status, reason, version and immutable decision timestamp. Enforce no self-approval for controlled actions. A decision and the underlying business transition must commit atomically. Rejected requests must not change the target object.

Insurance prior authorization and claims require a payer/contract model and local insurer rules; keep that scope separate until the clinic confirms it is required.

## 3. Accounting, cash and banks

### 3.1 Double-entry general ledger

Add a clinic-owned chart of accounts, fiscal periods, journal headers and journal lines. Every posted journal must:
- use MRU and decimal(18,2) amounts;
- contain at least two lines;
- have total debits exactly equal to total credits;
- reference active accounts and an open fiscal period;
- use a clinic-scoped operation UUID and unique source reference;
- be immutable after posting; corrections use linked reversal entries;
- be posted atomically with the source business event.

Never derive a balance from a mutable cached total as the accounting source of truth. Trial balance, profit/loss, balance sheet and cash flow must be derived from posted journal lines.

### 3.2 Required posting rules

| Business event | Debit | Credit |
|---|---|---|
| Issue a patient invoice | Accounts receivable | Dental service revenue |
| Receive cash payment | Cash on hand | Accounts receivable |
| Receive Bankily/Masrvi/mobile-money payment | Provider clearing account | Accounts receivable |
| Receive bank transfer | Bank account | Accounts receivable |
| Receive inventory before supplier invoice | Inventory | Goods received not invoiced |
| Validate supplier invoice | Goods received not invoiced; eligible recoverable tax only when legally applicable | Accounts payable |
| Pay supplier | Accounts payable | Cash/bank |
| Dispense/consume inventory | Cost of goods / clinical supplies expense | Inventory |
| Approved patient credit note | Sales returns / revenue adjustment | Accounts receivable |
| Refund previously collected cash | Accounts receivable / refund clearing | Cash/bank |

Tax treatment must be configurable and reviewed for Mauritanian law. Do not assume Indian GST/VAT examples or hard-code an unsupported tax rate.

### 3.3 Cash and bank controls

Implement:
- named cash drawers/registers and opening/closing sessions;
- opening float, immutable cash movements, counted closing cash and variance;
- supervisor approval for material cash differences;
- cash-to-bank/mobile-money transfer records with both sides posted once;
- bank/provider accounts with masked references only (never store credentials or PINs);
- statement import with duplicate detection, matching, unmatched items and reconciliation sign-off;
- refunds and reversals as new events, never destructive edits to payments;
- separate provider clearing accounts for Bankily, Masrvi, Sedad, BimBank, BCI Pay, Amanty and ordinary bank transfer where used by a clinic.

A payment must not be counted as settled merely because a client submitted it. Provider settlement and bank reconciliation are separate states.

## 4. Purchasing and inventory

### 4.1 Core records

- Supplier and supplier contact/payment terms.
- Item catalogue: medicine, dental material, consumable; SKU/barcode, unit, reorder point and active state.
- Purchase request and purchase order with approval history.
- Goods receipt (GRN), supplier invoice, supplier credit/return and AP payment.
- Batch/lot, expiry date, received quantity and remaining quantity.
- Append-only stock movement ledger with source, quantity, unit cost, user, time and operation UUID.

### 4.2 Invariants

- No negative on-hand quantity, including concurrent requests.
- Lock the item/batch rows or use an equivalent serializable strategy before posting an issue.
- Use FEFO (first-expiry-first-out) for medicine dispensing; expired or quarantined batches are unavailable.
- Keep inventory valuation policy explicit and clinic-configurable. The proposed default is moving weighted average for financial valuation while FEFO selects the physical medicine batch; confirm this policy with the accountant before posting live balances.
- A goods receipt increases stock only once; a supplier invoice does not increase stock a second time.
- Three-way match purchase order, goods receipt and supplier invoice; mismatches require approval.
- Stock adjustment, write-off, expiry disposal and supplier return require reason codes and approval thresholds.
- Posted stock movements are immutable; corrections use linked compensating movements.
- Inventory quantity and GL inventory value must reconcile.

## 5. Reports and print

Reports must be server-side, clinic-scoped and based on posted source records:
- daily/monthly revenue, collected vs outstanding;
- patient receivables and aging;
- supplier payables and aging;
- cash drawer close, variance and movement;
- bank/provider clearing and reconciliation;
- trial balance, general ledger, profit/loss, balance sheet and cash flow;
- stock on hand, movement history, valuation, reorder list, batches near expiry/expired;
- purchases, supplier performance and dispensing/consumption.

Printable documents:
- invoice and payment receipt (A4 and 80 mm);
- prescription (A4, bilingual Arabic/French);
- purchase order, goods receipt, supplier payment voucher;
- cash close and bank reconciliation report;
- stock movement and expiry report.

Arabic PDFs must embed a licensed Arabic-capable font and be tested for shaping, joining, RTL order, diacritics and numeric layout. French/Arabic documents must not mix directionality incorrectly. Receipts should show financial details only; do not print diagnoses or clinical notes. Include clinic legal identity, MRU, date/time, stable document reference and optional QR verification token without exposing a patient identifier in the QR URL.

## 6. Proposed tenant-owned schema and RLS registry

Every tenant-owned table below must have a non-null `ClinicId`, an EF multi-tenant filter, clinic-scoped foreign keys, ENABLE + FORCE ROW LEVEL SECURITY, one exact `dental_app`/`dental_migrator` permissive policy and the PUBLIC restrictive floor.

Proposed tables (final names must be frozen before migration):
- `MedicationRequests`, `MedicationDispenses`, `PatientConsents`, `ApprovalRequests`;
- `Accounts`, `FiscalPeriods`, `JournalEntries`, `JournalLines`;
- `CashBankAccounts`, `CashSessions`, `CashMovements`, `BankStatementLines`, `BankReconciliations`;
- `Suppliers`, `InventoryItems`, `InventoryBatches`, `StockMovements`;
- `PurchaseOrders`, `PurchaseOrderLines`, `GoodsReceipts`, `GoodsReceiptLines`, `SupplierInvoices`, `SupplierInvoiceLines`.

For every new tenant table, update all of the following in the same reviewed change:
1. EF entity, `DbSet`, precision/length/check constraints, indexes and composite clinic-aware foreign keys.
2. Additive PostgreSQL migration and rollback/recovery notes.
3. `RlsStartupGuard.RequiredTables` and the unknown-`ClinicId` table check.
4. RLS migration protected-table array and exact policies.
5. `scripts/smoke_rls.py` expected policy list plus cross-clinic read/write/FK attempts.
6. pgrls lint/proof inputs and artifacts.
7. PostgreSQL integration tests for clean schema and upgrade from the existing schema.

Never add a table with `ClinicId` while leaving it outside this registry.

## 7. API surface (proposed)

- `/api/v1/patients/{id}/medication-requests` — read/create prescriptions.
- `/api/v1/medication-requests/{id}/sign`, `/approve`, `/reject`, `/cancel`.
- `/api/v1/medication-requests/{id}/dispenses` — partial/full dispense events.
- `/api/v1/patients/{id}/consents` — record/revoke treatment consent.
- `/api/v1/approvals`, `/{id}/approve`, `/{id}/reject` — authorized internal approvals.
- `/api/v1/accounts`, `/api/v1/fiscal-periods`, `/api/v1/journal-entries`, `/{id}/post`, `/{id}/reverse`.
- `/api/v1/cash-sessions`, `/{id}/close`, `/api/v1/cash-movements`.
- `/api/v1/cash-bank-accounts`, `/api/v1/bank-statements/import`, `/api/v1/bank-reconciliations`.
- `/api/v1/suppliers`, `/api/v1/inventory/items`, `/batches`, `/stock-movements`.
- `/api/v1/purchase-orders`, `/{id}/submit`, `/{id}/approve`, `/goods-receipts`, `/supplier-invoices`.
- `/api/v1/reports/trial-balance`, `/general-ledger`, `/profit-loss`, `/balance-sheet`, `/cash-flow`, `/receivables`, `/payables`, `/inventory`.
- `/api/v1/documents/{type}/{id}/print-data` — read-only, authorized print projection.

All writes require operation UUIDs, payload-bound idempotency, role checks, tenant-aware foreign keys, audit metadata and transaction boundaries. Do not trust client totals, stock balances, account IDs or approval states.

## 8. Roles and segregation of duties

Use the existing clinic roles unless the owner approves a role-model change:
- owner: clinic configuration and exceptional approval;
- dentist: clinical records, prescriptions, treatment plan and consent workflow;
- assistant: permitted clinical support, not prescription signing or financial posting;
- reception: appointments and explicitly permitted payment intake, not journal posting or approvals;
- accountant: invoices, payments, journal review/posting, cash/bank reconciliation and reports;
- inventory/purchasing privileges should initially be explicit policies for owner/accountant rather than silently expanding receptionist privileges.

Keep the five-active-user-per-clinic limit. Enforce separation of duties for refunds, purchase orders, stock write-offs and material cash variances.

## 9. Required verification gates

### Backend and database
- Unit tests for all state transitions, amount/precision bounds, balanced journals, approval self-review, FEFO, expiry, idempotency and reversal.
- PostgreSQL 17 integration tests (not EF InMemory alone) for unique constraints, serializable races, row locks, composite FKs and transaction rollback.
- RLS direct tests for every new table: anonymous/no-context denial, clinic A/B isolation, forged ClinicId rejection, cross-tenant FK rejection, and role separation.
- Migration rehearsal on a clean database and a copy of the current synthetic schema; verify forward and recovery plan.
- Concurrency tests: same invoice/payment/receipt operation twice; two simultaneous stock issues for the last unit; duplicate GRN; duplicate bank statement import; competing approval decisions.
- Reconciliation invariants: every posted journal balances; every stock movement has a source; inventory GL agrees to stock valuation; every payment maps to one cash/bank clearing account.

### Flutter and printing
- Arabic/French widget tests and role visibility tests.
- No sensitive clinical fields in accountant/reception projections.
- PDF golden tests for Arabic shaping/RTL, French, decimal MRU formatting, A4 and 80 mm.
- Real printer tests only with synthetic data and test printers; verify cut, page width and QR readability.

### Release
- All workflow families must execute real steps and expose logs/artifacts.
- RLS/pgrls proof artifacts must be reviewed, not merely generated.
- Backup/restore must restore the ledger, inventory movements, prescriptions and printable documents consistently.
- Independent clinical, accounting, security and Mauritanian legal review before any real patient data or production deployment.

## 10. External standards and reference material

- HL7 FHIR R4 MedicationRequest: https://www.hl7.org/fhir/R4/medicationrequest.html
- HL7 FHIR R4 MedicationDispense: https://hl7.org/fhir/R4/medicationdispense.html
- ERPNext accounting and inventory documentation: https://docs.erpnext.com/
- GitHub Actions billing and usage: https://docs.github.com/en/actions/concepts/billing-and-usage
- GitHub Actions limits: https://docs.github.com/en/actions/reference/limits

FHIR is a workflow/data interoperability reference, not a substitute for Mauritanian prescribing law. ERPNext is a workflow/accounting reference, not a source to copy country-specific tax assumptions.

---

**Completion definition:** Phase 6 is complete only when the backend, database/RLS, Flutter workflows, financial posting, inventory reconciliation, print output, integration tests and restore evidence all pass. This document alone does not mark any module complete.

## 11. Mauritanian legal and accounting baseline (mandatory localization)

This project targets Mauritanian clinics. Generic FHIR/ERP patterns must be adapted to local law and the national accounting reference; do not substitute another country's regulatory rules.

### 11.1 Prescription content and prescriber eligibility

The Mauritanian Pharmacy Law **Loi n° 2010-022 du 10 février 2010**, Article 63, requires an individual prescription intended for one patient to include:
- prescriber's name, professional qualification and professional address;
- prescription date;
- patient's surname/name, age, weight and sex;
- medication under its INN (DCI) or brand name, strength and pharmaceutical form;
- dose/quantity per administration, frequency and treatment duration;
- prescriber's signature and stamp.

Article 64 reserves prescribing to legally qualified professionals (including physicians and dental surgeons) and refers to ministerial rules on the applicable prescribing lists. For this dental-clinic product, an application role such as `owner` is **not** proof of prescriber qualification. Prescriber authorization must be tied to a verified professional profile/credential; the initial dental workflow should only permit a verified dental prescriber. The clinic administrator must not gain prescribing rights merely by owning the tenant.

Article 66 refers hazardous/controlled substances to separate regulations and ministerial classification. Until the applicable controlled-substance lists and procedures have been verified, do not treat a free-text medication field as sufficient for controlled-drug prescribing or dispensing.

**Implementation consequence:** the signed/printable prescription must snapshot the legally required patient and prescriber fields at the time of issue. A mutable profile lookup at print time is insufficient for a historical document. Missing required fields must block final issue/print, not be silently omitted. The paper prescription needs the legally required signature/stamp; an application audit timestamp is not, by itself, a qualified electronic signature.

### 11.2 Telemedicine and electronic prescriptions

Mauritania's **Décret n° 2023-118 du 02 octobre 2023** specifically regulates telemedicine:
- Article 6 describes an electronic medical prescription created in the context of telemedicine and identifies the medical professional, electronic signature, examination date and patient identity.
- Article 16 requires data used for telemedicine to be hosted/stored in Mauritania and incorporated into the patient's electronic medical record under the specified framework.
- Article 17 requires digital reports and prescriptions resulting from a telemedicine act to be reinforced by an electronic signature.
- Article 18 excludes internationally controlled medicines from the telemedicine pharmacy-dispensing permission; Article 18 also refers to a Minister of Health order defining the conditions and modalities for electronic medical prescriptions.
- Article 19 includes traceability, consent and a minimum ten-year retention requirement for telemedicine records in the stated context.

Do not label the current in-app `SignedAt` state as a legally qualified electronic signature. Before enabling telemedicine/e-prescription, obtain and implement the applicable ministerial order, required authorization, data-hosting constraints, electronic-signature trust chain and controlled-medicine exclusions. The telemedicine-specific provisions must not be generalized to every in-person clinic encounter without legal review.

### 11.3 National accounting framework: PCM, not assumed SYSCOHADA

Use the **Plan Comptable Mauritanien (PCM 96)** as the initial local reference for the clinic chart of accounts, subject to confirmation of the latest version and any sector-specific updates by a Mauritanian chartered accountant. Do not silently import SYSCOHADA account codes or another country's chart of accounts.

PCM 96 organizes the general ledger around:
- Classes 1–5: balance-sheet accounts (capital/long-term financing, fixed assets, stocks, third parties, financial accounts);
- Classes 6–7: expenses and income;
- Class 8: result/closing accounts;
- Class 9: analytical/management accounting;
- Class 0: opening/closing and special accounts.

Examples in the PCM structure relevant to the clinic include class 3 for stocks, class 4 for suppliers/clients and other third parties, class 5 account 55 for banks and account 56 for cash, class 6 account 60 for purchases/stock variation, and class 7 account 70 for sales. The precise subaccounts must be configured from the current approved PCM and the clinic's accountant-approved mapping.

The DGTF states that the National Accounting Council/DGTF is working to modernize and update the PCM. Therefore:
- version the chart of accounts and preserve the version used by each posted journal;
- keep account codes, names, normal balance, reporting groups and tax mappings configurable;
- do not hard-code a single static PCM list into business logic;
- keep operational subledgers (AR/AP, cash, bank, stock) reconciled to the GL.

### 11.4 MRU, taxes and reporting

MRU is the accounting base currency for this product. Legacy MRO values must be converted explicitly and never mixed in a single ledger. Store currency and conversion evidence for any foreign-currency transaction.

Tax rules must be configurable by effective date, transaction category, exemption/zero-rate status and account mapping. Secondary 2026 tax summaries report a general Mauritanian VAT rate of 16% alongside special rates/exemptions and a separate financial-activities tax; these values must be confirmed against current DGI legislation and the clinic's tax status before production. Never hard-code one VAT percentage for every dental service, purchase or payment.

### 11.5 Official/local references

- Mauritanian Pharmacy Law 2010-022 (official journal copy hosted by WHO CPCD): https://extranet.who.int/cpcd/sites/default/files/public_file_repository/MRT_Mauritania_Loi_No-2010-022-du-10-fevrier-2010-relative-a-la-pharmacie_2010.pdf
- Mauritanian Official Journal, 15 November 2023, Décret 2023-118 on telemedicine: https://www.msgg.gov.mr/sites/default/files/2023-11/J.O.-1545F-DU-15.11.2023-1.pdf
- DGTF, Mauritanian Plan Comptable and technical manuals: https://www.dgtf.gov.mr/fr/documentation/guides-techniques
- ONEC-RIM, Plan Comptable Mauritanien PCM 96 and reference texts: https://www.onec-rim.mr/ressources
- DGTF, National Accounting Council / PCM modernization context: https://www.dgtf.gov.mr/fr/gouvernance-tutelle-financiere/normalisation-comptable-cnc



## Implementation update — PCM general-ledger foundation

The integrated Phase 6 branch now adds clinic-scoped fiscal periods, PCM-versioned chart accounts, balanced journal entries/lines, posting and exact reversal workflows, plus trial-balance and preliminary class-based P&L/balance-sheet-account reports. Database enforcement includes FORCE RLS, composite same-clinic foreign keys, column-scoped grants, append-only journal lines and triggers for balanced posting, reversal integrity, non-overlapping periods and period closure.

No chart codes are seeded or treated as authoritative. The accountant must select/import the applicable PCM edition and approve each account mapping. Invoices and payments are not yet auto-posted; cash sessions, bank/wallet reconciliation, purchasing, stock/COGS, tax, opening balances, closing entries and statutory reports remain release gates. The current reports are operational previews, not audited statutory financial statements.


## Phase 6 delivery status (2026-11-22)

| Workstream | Current implementation | Status |
|---|---|---|
| Prescriptions | Prescription request/sign/cancel and print projection hardening in PR #65 | Draft; legal completeness and runtime validation pending |
| Treatment billing | Completed-only billing, invoice linkage, payment receipt/print data in PR #68 | Draft; no automatic GL posting |
| Appointment workflow | Check-in/check-out timestamps and waiting-room queue in PR #68 | Draft |
| General ledger | PCM-versioned accounts, fiscal periods, balanced journals, posting/reversal and preliminary reports in PR #69 | Draft; no opening balances or subledger integration |
| Clinical/financial approvals | No generic approval or insurance preauthorization workflow yet | Not implemented |
| Cash registers | No cash sessions, opening/closing counts, cashier shifts or cash movement ledger | Not implemented |
| Banks and wallets | No bank/wallet account registry, statement import, transfer or reconciliation | Not implemented |
| Purchasing and suppliers | No supplier master, purchase orders, goods receipts or AP subledger | Not implemented |
| Inventory | No stock ledger, lots, costing, returns, inventory valuation or COGS integration | Not implemented |
| Tax and statutory accounting | No DGI tax engine, tax invoice sequence, opening/closing entries or approved statutory statement layouts | Not implemented |
| Reports and printing | Trial balance and preliminary P&L/balance-sheet account projections; invoice/receipt data projections | Partial; no cash flow, aging, final PDF/A4/58/80mm rendering or print acceptance |
| CI / acceptance | PR #54 and PR #68 record runner_id=0, no steps/logs; exact owner-side cause unconfirmed | Blocked; no build or test suite has executed |

**Release decision:** Phase 6 is not complete and must not be marked done. Keep PRs #65, #68 and #69 Draft/unmerged. Resolve runner allocation, execute the full backend/PostgreSQL/RLS/API gate, review all failures and evidence, then complete approvals, cash/bank, purchasing, inventory, tax, statutory reporting and final print/device acceptance before production.
