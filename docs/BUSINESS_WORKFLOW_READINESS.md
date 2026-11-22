# Business workflows / سير العمل الإداري / Parcours de gestion

Use synthetic data only. These endpoints run inside the shared `/api/v1` route
group, so every authenticated operation receives a transaction-local signed RLS
context and online account revalidation. Role authorization is checked separately.

## Implemented and integrated

- Completed treatment items can produce one invoice containing the selected items
  (maximum 25). The request's operation UUID binds the patient and exact item set.
  Billed items cannot have their clinical status changed. Invoice linkage is
  constrained by clinic and cannot reference another clinic's invoice.
- A payment has a stable `RCPT-<full payment UUID>` reference and creation time.
  `GET /api/v1/payments/{id}/receipt` preserves the original amount, method and
  reference. Its `Current*` fields deliberately show the current invoice balance.
- Owner/accountant can append partial refunds using
  `POST /api/v1/payments/{id}/refunds`, with `operationId`, `amountMru` and a
  controlled `reasonCode`: `duplicate_payment`, `service_cancelled`,
  `billing_correction`, or `patient_request`. Reception can collect payments but
  cannot authorize refunds. No clinical notes are accepted as refund reasons.
- A refund does not edit or delete its payment. The cumulative refunds cannot
  exceed that payment. Payment/refund aggregate checks use SERIALIZABLE isolation;
  a conflicting transaction receives HTTP 409 and must retry with the same UUID.
  Exact retries return the original entry; changed payloads return HTTP 409.
- Refunds reopen the invoice balance. Invoice directory, invoice detail, receipts
  and subsequent overpayment checks consistently use gross payments minus refunds.
  Money is MRU with at most two decimal places.
- `GET /api/v1/reports/cash-movements?from=...&until=...` returns cash movement
  totals grouped by original payment method, with a half-open UTC date interval
  of at most 366 days. Owner/accountant only; no patient identities or diagnoses.
- Check-in/check-out record arrival/completion timestamps. Safe check-in retries
  preserve the timestamp. `GET /api/v1/appointments/queue` returns only the clinic's
  checked-in patients, ordered by arrival, with wait duration and assigned resources.
- The separate `/api/v1/waitlist` workflow stores appointment preferences and uses
  versions when linking a matching scheduled appointment. The `/notify` action
  records a staff-confirmed contact; it does **not** send an SMS, email or push.
- Staff provisioning/deactivation and the active-account limit remain enforced by
  the existing owner-only endpoints and transaction filter.

Financial entries and reads write metadata-only audit events. Cross-clinic
invoice, receipt, refund, treatment, arrival queue and waitlist access is denied.

## Verification

`BillingRefundTests` exercises partial/cumulative refunds, exact replay,
payload mismatch and foreign-clinic denial using an EF in-memory database.
It does not prove PostgreSQL isolation or transaction behavior.

`scripts/smoke_business.py` is the real API/PostgreSQL suite. It checks role and
clinic boundaries, canonical routes, receipt stability, refund limits and
concurrent over-refund attempts, net balances and repayment, treatment invoice
locking/retries, queue transitions, waitlist versions and cash-report totals.
Bootstrap `clinic-business-a@example.invalid` and
`clinic-business-b@example.invalid` with the demo command first. Start a fresh API
process before this suite so earlier tests do not exhaust the shared login rate
limiter. The script creates synthetic records and must use a disposable database.
Do not treat a checked-in test script as evidence that it has passed; use the CI
artifacts and the task's verification report for actual outcomes.

### Recorded integration run (2026-11-22)

The integration branch completed the synthetic PostgreSQL API suite with **60
PASS markers**, including the competing-refund transaction test. The generated
`artifacts/api-smoke/smoke_business.txt` records its outcome. The shared backend
unit report contained **34 passing business tests** (refunds, treatment billing,
waitlist and appointment rules) within **123 passing non-Docker tests** at this
checkpoint. The reports are CI/workspace artifacts, not committed medical data.
These results cover the tested scenarios and do not replace fiscal review or
pilot acceptance.

## Remaining / المتبقي / À terminer

**العربية:** هذه إضافة قابلة للاختبار للفواتير والإيصالات والمرتجعات وقوائم
الانتظار، وليست إغلاقًا لكل متطلبات المحاسبة. ما زال يلزم دفتر قيود مزدوج
ودليل حسابات وإقفال الصندوق والتسوية والمطابقة البنكية، واعتماد ترقيم الفواتير
والإيصالات وقواعد الضرائب من محاسب محلي. لا توجد بعد إدارة مكتملة للمخزون
والموردين والمشتريات ودفعات المواد وصلاحيتها واستهلاكها وربطها بالمعالجة، ولا
لوحة تقارير شاملة. التنبيهات الآلية تحتاج قناة إرسال فعلية وموافقة المستفيد
ومعالجة إعادة المحاولة. نقل ملكية العيادة والتعيين المتقدم للموظفين يحتاجان
تصميمًا واختبارات إضافية. قبول أطباء الأسنان والعيادات التجريبية لم يُنفذ
داخل هذه البيئة.

**Français :** les factures, reçus, remboursements et listes d'attente sont des
parcours techniques vérifiables. La comptabilité complète reste à réaliser :
plan comptable, écritures en partie double, clôture de caisse, rapprochements
bancaires et validation fiscale locale de la numérotation. Le stock, les achats,
les fournisseurs, lots, dates de péremption et consommations par soin ne sont pas
implémentés. Les notifications nécessitent un canal réel, le consentement et une
gestion fiable des reprises. La cession de propriété et la gestion avancée du
personnel demandent un travail supplémentaire. L'acceptation par les dentistes et
les cliniques pilotes reste une étape externe.
