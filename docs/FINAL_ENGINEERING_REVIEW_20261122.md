# Final engineering review — Dental Clinics MR
**Snapshot:** 2026-11-22 UTC | **Reviewed baseline:** \`main\` at \`90c56cb3f576b1012497978a5e765bb009de03fd\` | **Scope:** repository metadata, all 69 branch names/heads, 61 PR metadata records, 14 issue records, selected current code/changed-file sets, workflow jobs, and documentation.

> **Release disposition: NO-GO.** Synthetic data only. No real patient data, clinical deployment, inter-clinic sharing or unreviewed PR merging. This is a static/remote-evidence assessment, **not** a completed penetration test or acceptance audit.

## Evidence and limitations
- [main tree](https://github.com/eghallawy-creator/dental-clinics-mr/tree/main), [all branches](https://github.com/eghallawy-creator/dental-clinics-mr/branches), [PRs](https://github.com/eghallawy-creator/dental-clinics-mr/pulls?q=is%3Apr), [issues](https://github.com/eghallawy-creator/dental-clinics-mr/issues), [eight-phase acceptance issue #70](https://github.com/eghallawy-creator/dental-clinics-mr/issues/70).
- GitHub metadata: 69 branches; 61 PRs (30 open, 31 closed, 19 merged); 14 open issues; \`main\` reports \`protected=false\`. A GitHub PR reporting \`mergeable=true\` is **not** equivalent to security/test approval.
- Current main includes prototype .NET 10/EF + PostgreSQL APIs, Flutter prototype, synthetic-only PowerSync/Drift labs and local synthetic restic drill. [README](../README.md) explicitly disallows patient data; [migrations README](../infra/migrations/README.md) says there is **no approved production EF migration baseline**; [Flutter pubspec](../apps/clinic_app/pubspec.yaml) does not include native iOS/Android/Windows scaffolds in \`main\`.
- Newest observed [CI quality gate run 45083803522](https://github.com/eghallawy-creator/dental-clinics-mr/actions/runs/45083803522) and [RLS smoke run 45083912240](https://github.com/eghallawy-creator/dental-clinics-mr/actions/runs/45083912240) have jobs with \`runner_id=0\`, empty runner name and **zero steps**. These are runner-allocation failures, not application-test failures; underlying cause is **unconfirmed**. Earlier green runs apply to earlier commit(s), not to the present PR heads. See [#45](https://github.com/eghallawy-creator/dental-clinics-mr/issues/45) and [#57](https://github.com/eghallawy-creator/dental-clinics-mr/issues/57).
- No successful end-to-end build, device installation, full migration, load test, independent restore, clinical UAT, penetration test or legal sign-off on the current integration head was established by this review. Do **not** infer percentages of code completion.

## Eight-phase status (acceptance, not commit counts)

| Phase | Status | Evidence and acceptance blocker |
| --- | --- | --- |
| 1. CI / quality / release governance | **معطلة — Blocked** | [#54](https://github.com/eghallawy-creator/dental-clinics-mr/pull/54), [#45](https://github.com/eghallawy-creator/dental-clinics-mr/issues/45); current job allocation fails, \`main\` unprotected. |
| 2. Tenant security / RLS / migrations | **منفذة ولم تختبر — Draft, unverified** | [#31](https://github.com/eghallawy-creator/dental-clinics-mr/pull/31) → [#43](https://github.com/eghallawy-creator/dental-clinics-mr/pull/43) → [#59](https://github.com/eghallawy-creator/dental-clinics-mr/pull/59) → [#74](https://github.com/eghallawy-creator/dental-clinics-mr/pull/74). Database role bootstrap/CI fixes require PostgreSQL and CI proof. |
| 3. Encrypted offline/sync | **جزئية — Partial** | [#35](https://github.com/eghallawy-creator/dental-clinics-mr/pull/35), [#38](https://github.com/eghallawy-creator/dental-clinics-mr/pull/38), [#40](https://github.com/eghallawy-creator/dental-clinics-mr/pull/40), [#48](https://github.com/eghallawy-creator/dental-clinics-mr/pull/48), [#66](https://github.com/eghallawy-creator/dental-clinics-mr/pull/66). Two-device offline, revocation, reconnect/conflict and data-preservation proof missing. |
| 4. Medical files / object storage | **منفذة ولم تختبر — Draft, unverified** | [#32](https://github.com/eghallawy-creator/dental-clinics-mr/pull/32), [#42](https://github.com/eghallawy-creator/dental-clinics-mr/pull/42), [#62](https://github.com/eghallawy-creator/dental-clinics-mr/pull/62), [#64](https://github.com/eghallawy-creator/dental-clinics-mr/pull/64), alternative [#71](https://github.com/eghallawy-creator/dental-clinics-mr/pull/71). No reviewed production KMS/antivirus/restore evidence; competing services must be reconciled. |
| 5. Backups and disaster recovery | **جزئية — Partial** | Local synthetic restic script in main; [#37](https://github.com/eghallawy-creator/dental-clinics-mr/pull/37) and [#75](https://github.com/eghallawy-creator/dental-clinics-mr/pull/75) are draft. Offsite, immutable restore/PITR and measured RPO/RTO not accepted. |
| 6. Clinical/financial workflows | **جزئية — Partial** | Base appointments, patients, visits, invoice/payment prototypes in main; [#51](https://github.com/eghallawy-creator/dental-clinics-mr/pull/51), [#52](https://github.com/eghallawy-creator/dental-clinics-mr/pull/52), [#61](https://github.com/eghallawy-creator/dental-clinics-mr/pull/61), [#65](https://github.com/eghallawy-creator/dental-clinics-mr/pull/65), [#67](https://github.com/eghallawy-creator/dental-clinics-mr/pull/67), [#68](https://github.com/eghallawy-creator/dental-clinics-mr/pull/68), [#69](https://github.com/eghallawy-creator/dental-clinics-mr/pull/69) not accepted. Procurement, stock/expiry, bank reconciliation, final Arabic/French print/Excel and clinical approval still require evidence. |
| 7. Native iOS/Android/Windows | **منفذة ولم تختبر — Draft, unverified** | [#47](https://github.com/eghallawy-creator/dental-clinics-mr/pull/47): Flutter toolchains/QA/release scripts. Signed device release, physical iPhone 13 install and production UX acceptance unproven. [#73](https://github.com/eghallawy-creator/dental-clinics-mr/pull/73) is a **PWA** with Vercel config, not the requested native-app solution. |
| 8. Independent production hosting / pilot | **جزئية — Planning only** | [#56](https://github.com/eghallawy-creator/dental-clinics-mr/pull/56): launch plan/Caddy sample, **not** a deployed Linux/PostgreSQL/HTTPS/monitoring stack. No pilot, security sign-off or legal approval verified. |

**No phase can be classified “مكتملة ومختبرة” (fully completed and tested) on the current acceptance evidence.** No phase-level percentage is calculated.

## Each open issue (status + next required proof)

| Issue | Status | Missing acceptance / action |
| --- | --- | --- |
| [#2 Staff/MFA/revocation](https://github.com/eghallawy-creator/dental-clinics-mr/issues/2) | جزئية | MFA, invitation/reset, device/session revocation and tests. |
| [#3 Offline sync](https://github.com/eghallawy-creator/dental-clinics-mr/issues/3) | جزئية | Encryption and real multi-device conflict/idempotency trials. |
| [#4 EHR](https://github.com/eghallawy-creator/dental-clinics-mr/issues/4) | جزئية | Clinical sign-off, role/record tests, completed longitudinal workflows. |
| [#5 Finance](https://github.com/eghallawy-creator/dental-clinics-mr/issues/5) | جزئية | Ledger reconciliation, refunds, AR, banks, reports and independent financial UAT. |
| [#6 Consent/legal](https://github.com/eghallawy-creator/dental-clinics-mr/issues/6) | غير منفذة | Real consent-based cross-clinic exchange intentionally disabled; legal assessment required. |
| [#7 QA/install/recovery](https://github.com/eghallawy-creator/dental-clinics-mr/issues/7) | معطلة | Runner recovery, packaging, physical devices and restore evidence. |
| [#9 Odontogram/EHR](https://github.com/eghallawy-creator/dental-clinics-mr/issues/9) | جزئية | Integrated clinical record, image and consent tests. |
| [#10 Offline/LAN](https://github.com/eghallawy-creator/dental-clinics-mr/issues/10) | جزئية | Safe clinical cache, LAN gateway, two-device replay/conflict tests. |
| [#11 Exchange consent](https://github.com/eghallawy-creator/dental-clinics-mr/issues/11) | غير منفذة | Verified identity, expiry/revocation, negative authorisation and regulator approval. |
| [#12 Release gate](https://github.com/eghallawy-creator/dental-clinics-mr/issues/12) | معطلة | Security, ledger, backup, hosting, clinics pilot, legal sign-off. |
| [#45 Runner allocation](https://github.com/eghallawy-creator/dental-clinics-mr/issues/45) | معطلة | Owner Actions/usage/policy check; rerun must show nonzero runner ID and steps. |
| [#46 tus uploads](https://github.com/eghallawy-creator/dental-clinics-mr/issues/46) | منفذة ولم تختبر | Review #62/#64 service integration, scanner/KMS outage and byte-restore evidence. |
| [#57 Runner/release](https://github.com/eghallawy-creator/dental-clinics-mr/issues/57) | معطلة | Same runner blocker, independent smoke/backend/Flutter proof. |
| [#70 Eight-phase tracker](https://github.com/eghallawy-creator/dental-clinics-mr/issues/70) | معطلة | All eight sign-off checklists remain open. |

## Integration collisions and dependency ordering
1. **Do not merge [#72](https://github.com/eghallawy-creator/dental-clinics-mr/pull/72) directly.** Its 190-file patch touches RLS, EF and raw SQL migrations, billing, medical files, sync, native release and backups. Demand a merge matrix, clean build, API route inventory, schema-drift/rollback test and functional regression suite. The \`mergeable=true\` metadata does not establish functional compatibility.
2. **RLS canonical chain:** #31 → #43 → #59 → #74 (with #74 addressing role-bootstrap + shell fail-closed). Keep earlier superseded #28/#39/#41/#44/#53 out of the merge queue; do not flatten the stack without re-running tenant-isolation, \`BYPASSRLS\` and append-only audit tests.
3. **Prescription duplication:** #61 and #65 implement a similar medication slice; #67 already contains the **same blob SHA** for \`backend/Dental.Api/MedicationEndpoints.cs\` as #65 (\`40768f21e26d1d539cb696ad3528aa175163bc6a\`). Choose one canonical implementation and migrate its schema exactly once; do not cherry-pick both blindly.
4. **Clinical billing/queue overlap:** #51 → #52 is partly integrated by #67/#68. Reconcile mappings, timestamps, invoice idempotency and route registration instead of applying parallel migrations twice.
5. **Two competing medical-file subsystems:** #42 uses \`MedicalFileEndpoints\` with \`/patients/{patientId}/medical-files\`; #71 adds \`ClinicalFileEndpoints\` with \`/api/v1/patients/{patientId}/files\`. These are **different paths**, so a direct route collision is not demonstrated, but they duplicate the storage/API domain and differ in metadata and encryption contracts. Select one reviewed service/metadata schema; assess migration interoperability before enabling either.
6. **Sync overlap:** #35/#38/#40/#43/#66 touch device auth, tokens, Flutter offline state and migrations. Assign one schema owner and validate device revocation before any clinical data sync.
7. **Backup stack:** #37 → #75; do not confuse synthetic restore scripts with a successful offsite/PITR drill.
8. **Hosting policy:** [#73](https://github.com/eghallawy-creator/dental-clinics-mr/pull/73) commits \`apps/odontogram_web/vercel.json\`, contrary to the explicit **no Vercel** decision. The PR is also a PWA and does not meet native iPhone testing requirements. Keep separate or remove the deployment artifact before reconsideration.

## Security / licensing / quality assessment
- **Security:** DB-level RLS, production migration/least-privilege bootstrap and audit immutability are draft; manual claim-scoped EF filters in main alone are not accepted tenant isolation. Test cross-clinic read/write/foreign keys, owner/admin bypass, replay, revoked staff/device and raw SQL paths.
- **Dependencies/licenses:** [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) records selected direct MIT/BSD/Apache attributions, **not** a verified recursive license bill of materials. No verified vulnerability scan for the exact current dependency graph; perform \`dotnet restore -p:NuGetAuditMode=all\`, \`dotnet list package --vulnerable --include-transitive\`, \`flutter pub get\`, audit pub/npm lockfiles, plus SBOM and SPDX license review in CI. Do not label any package vulnerable or compliant without scan results.
- **Database:** No successful performance/load query plan/PITR proof on the active integration branch. Benchmark 200-clinic target with indexed tenant filters, \`EXPLAIN (ANALYZE, BUFFERS)\`, concurrent appointments, invoices and cross-clinic denial, then rehearse additive migrations/rollback against synthetic snapshots.
- **API:** Check full authenticated route inventory, tenant policy, method/route compatibility and real database behavior; no full OpenAPI contract compatibility run was established.
- **UI/accessibility/languages:** Arabic prototype exists; validated French LTR, accessible focus/navigation, screen-reader labels, text scaling and real device QA **not established**. Do not substitute PWA for native Flutter.
- **Production/privacy:** No verified host/domain, TLS cert, encrypted object store, offsite backup, alert response, runbook drill or DPIA/clinic consent sign-off. Mauritanian legal requirements require human legal review before sensitive health processing.
- **No-Vercel static policy addition:** \`scripts/check_hosting_policy.py\`, \`tests/test_hosting_policy.py\`, and \`.github/workflows/hosting-policy.yml\` detect prohibited Vercel/Now deployment manifests. This is **only** a local static guard; it does not prove secure hosting. Local Python unit tests were executed separately; GitHub-hosted CI remains unverified while runner allocation fails.

## Repair order / release go-no-go
1. **Owner action:** restore GitHub runner allocation (#45/#57), enable/protect \`main\` with required checks, disable unreviewed bypass, enforce review. Verify an actually assigned runner before trusting any CI badge.
2. Resolve #74 / #59 / #43 / #31 as one isolated security baseline with postgres RLS tenant tests, pgrls evidence, authentic migrations and least privilege. Re-run on exact integration SHA.
3. Split/reconcile #72 instead of direct merge; remove duplicate modules/migrations, compare API contract inventory, add negative tests.
4. Complete sync/offline/storage and independent backup restore; record integrity hashes, RPO/RTO and fail-closed behavior.
5. Finish clinical/financial ledger and invoice-to-treatment UAT with synthetic records, MRU and Arabic/FR usability/accessibility.
6. Build/sign native iOS/Android/Windows binaries and test on devices (iOS signing requires appropriate Apple/Mac credentials); no Vercel.
7. Provision dedicated Linux infrastructure, HTTPS, domain, secrets vault, monitoring, encrypted backups; perform threat model, privacy/legal review, and a controlled synthetic clinic pilot.
8. Approve real-data launch **only** with auditable CI, security, clinical, legal, operations and owner sign-offs. Until then, **NO-GO**.

**Important:** This review does not declare any existing PR safe to merge. A PR link is evidence that a proposal exists, not evidence that tests passed or the feature is complete.
