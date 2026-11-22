# Phase 6 — real Excel invoice export and patient-journey regression

Status: **draft implementation, not an accepted clinical or accounting release**.
Depends on integration PR #72. This change is **not on main** and requires an independent review.

## Actual functionality

- Authenticated `GET /api/v1/reports/invoices.xlsx` returns a genuine OOXML
  `.xlsx` binary, with internal ZIP package relations and typed numeric MRU
  values; it is not HTML or CSV renamed to Excel.
- Available only to the clinic `owner` and `accountant` roles. It executes
  inside the existing transaction-local signed PostgreSQL RLS context.
- Reads invoice and payment/refund balances from PostgreSQL. The amount paid is
  **gross payments less cumulative refunds**; outstanding MRU balances reflect
  the same logic as the billing API. A refund does not rewrite a historical payment.
- Excludes patient identity, diagnoses, clinical notes, dental procedures,
  treatment records and free-form invoice descriptions. The only identifier in
  the workbook is the invoice UUID.
- Uses Excel inline strings and numeric money cells; no formula, macro or external
  link content. Bilingual French/Arabic column headings use MRU.
- Returns a **409 `export_limit_exceeded`** if a clinic has over 500 invoices.
  The API never silently truncates records; date filters/pagination and larger
  asynchronous exports need a separate, reviewed feature.
- `Cache-Control: no-store`, `X-Content-Type-Options: nosniff` and
  metadata-only access audit.

## Flutter UI backed by PostgreSQL

The owner/accountant navigation now includes a bilingual **Reports / التقارير**
screen which calls the existing protected `GET /api/v1/reports/cash-movements`
endpoint for the current UTC calendar month. It displays actual gross receipts,
refunds and net MRU cash movement by payment method, rather than static dashboard
numbers. Access is limited in both the navigation and API; reception cannot use
the reporting endpoint. Two Flutter widget tests exercise Arabic and French
rendering with a deterministic API fake. The separate Excel download is currently
available **as an authenticated API**, not as a Flutter file-sharing flow; never
present an inactive UI button as a completed export.

## Executable checks (synthetic fixtures only)

`backend/Dental.Api.Tests/FinancialExportTests.cs` checks the ZIP/OOXML
structures, money cell values, the absence of formula elements/macros,
bilingual headings, an empty workbook and fractional MRU precision.

`scripts/smoke_exports.py` exercises the **real authenticated API and
PostgreSQL**, not an in-memory controller mock:

1. Register a synthetic patient at clinic A, book/check in/check out an appointment,
   save a synthetic clinician examination (FDI 36), and verify clinic B cannot read it.
2. Complete one stored treatment item; bill it from its persisted fee, verify
   exact operation-UUID replay, prevent duplicate billing and foreign-clinic reads.
3. Record a payment and a partial refund. Download the Excel workbook and verify
   `99.95` MRU total, `20.50` MRU net received and `79.45` MRU remaining.
4. Confirm anonymous export is denied; verify the clinic B workbook does not
   contain clinic A's invoice, and workbook XML includes no patient name,
   clinical note, external link or formula.

CI invokes this suite from `scripts/run_api_smoke.sh` in a fresh API process
to keep login rate limits effective. The smoke is only considered successful
when the API, PostgreSQL migrations, role fixtures and real test execution
have run. Run `python3 -m py_compile scripts/smoke_exports.py` as a local
syntax preflight.

## Example

```bash
curl -fS -H "Authorization: Bearer ${OWNER_OR_ACCOUNTANT_TOKEN}" \
  -o factures-mru.xlsx "https://YOUR-TEST-API/api/v1/reports/invoices.xlsx"
```

Do not paste access tokens into terminals shared with others or commit them
to Git. Treat exported financial files as confidential.

## Not finished

This implementation is **not** fiscal e-invoicing, a validated Mauritanian PCM
ledger, a statutory PDF invoice, an Arabic RTL PDF renderer, an Excel inventory
report, or a fully localized Flutter report screen. See PR #69 for an unmerged
manual double-entry GL foundation; cash/bank reconciliation, supplier purchasing,
FEFO lots, inventory and medications, consent/approvals and statutory statements
remain independent clinical/financial work. Do not claim those modules are done
or merge/deploy solely because this export works. An accountant and medical
reviewer must validate a complete end-to-end workflow before real clinical use.

### AR / FR

**العربية:** تصدير Excel حقيقي لفواتير العيادة مع أرصدتها، دون بيانات المرضى
الطبية، واختبار رحلة علاج اصطناعية عبر قاعدة البيانات. ليس PDF ضريبيًا
معتمدًا ولا نظام محاسبة أو مخزون مكتملًا.

**Français :** export Excel natif et isolé par cabinet, avec montants MRU nets
des remboursements. Parcours patient synthétique couvert par un test d'intégration
à exécuter. Ne constitue pas une validation clinique, fiscale ou comptable.
