# Phase 7 mobile integration dependency gate

## Current state

PR #47 (`feat/mobile-release-completion-20261122`) is based directly on `main`. It contains an Arabic-first online REST client and a synthetic-only offline demo. It does **not** contain the clinical PowerSync connector, encrypted clinical cache, device lease flow, or server upload contract.

The following dependencies were inspected on 2026-11-22. They remain open Draft PRs and are not part of `main`:

| PR | Scope | Current relationship to mobile PR #47 |
|---|---|---|
| [#40](https://github.com/eghallawy-creator/dental-clinics-mr/pull/40) | Clinical encrypted PowerSync database, device-bound offline lease, connector, sync upload API, conflict preservation | The closest full clinical-sync implementation, but still Draft and GitHub reports it non-mergeable. Its branch changes `main.dart`, `api.dart`, `session_store.dart` and `pubspec.yaml`; integration requires a reviewed merge/rebase, not copying only the connector file. |
| [#35](https://github.com/eghallawy-creator/dental-clinics-mr/pull/35), [#38](https://github.com/eghallawy-creator/dental-clinics-mr/pull/38), [#48](https://github.com/eghallawy-creator/dental-clinics-mr/pull/48) | Earlier synthetic encrypted lab, device registry/token broker, offline upload contract | Also open Draft; #38 is based on #35 and #48 is based on #38. Do not combine with #40 until the project chooses one canonical PowerSync implementation. |
| [#51](https://github.com/eghallawy-creator/dental-clinics-mr/pull/51) | Treatment-to-invoice linkage and billing endpoints | Open Draft; its backend and Flutter workflow changes are not in `main`. |
| [#52](https://github.com/eghallawy-creator/dental-clinics-mr/pull/52) | Appointment queue, arrival and completion timestamps | Open Draft and stacked on #51. |
| [#55](https://github.com/eghallawy-creator/dental-clinics-mr/pull/55) | Phase 6 clinical/financial blueprint | Open Draft documentation; not an implementation merge. |
| [#61](https://github.com/eghallawy-creator/dental-clinics-mr/pull/61) and [#65](https://github.com/eghallawy-creator/dental-clinics-mr/pull/65) | Tenant-isolated medication requests/prescription core | Both remain open Draft and are based on different RLS/security branches; reconcile to one reviewed implementation before mobile integration. |

## Source-level findings

- PR #40 includes `clinical_offline_database.dart`, `clinical_sync_session.dart`, `dental_powersync_connector.dart`, device key/lease components and server upload endpoints. PR #47's current `main.dart` does not wire those components.
- PR #40's `main.dart` duplicate tail was removed in commit `99e34b980c1fd3a9cc3544a462af05e3389b61ad`; structural inspection now finds one state class and one each of `addPatient`, `addVisit` and `build`. GitHub still reports PR #40 as non-mergeable, and no Flutter workflow/test result is attached to the cleanup commit. A full diff/base reconciliation and runtime review are still required before it can be used.
- PR #47's client currently calls REST endpoints for patients, visits, appointments and invoices, but its local offline demo is not the clinical sync path. The UI explicitly warns that clinical offline sync and medical-file transfer are not implemented.
- PR #47's current `api.dart` is a simple HTTP client and is not the stricter API client/connector contract present in PR #40.

## Required merge/integration order

1. Select and review one canonical clinical PowerSync implementation (prefer evaluating #40 against #35/#38/#48 rather than merging both designs).
2. Reconcile its branch with current `main` (the duplicate-tail source cleanup is committed), then pass backend, PostgreSQL/two-clinic, encrypted database, device-revocation, conflict and restore tests.
3. Reconcile #51 and #52 on the approved phase-6 base; verify the exact API contracts and role/tenant behavior.
4. Reconcile #61/#65 into one medication-request implementation on the latest approved RLS base.
5. Rebase/merge the mobile app onto the approved backend base and wire the screens to the real clinical session, encrypted database, sync queue and versioned domain APIs.
6. Add French ARB resources and translate every screen/form/error/status; derive RTL/LTR from the selected locale.
7. Commit reviewed native runner projects and dependency lockfiles, then run Flutter analyze/tests, Android API 36, iOS Simulator, Windows, Maestro and physical-device acceptance on available runners.

## Merge policy

Keep PR #47 Draft. Do not claim full phase-7 completion, do not merge it to `main`, and do not enter real patient data until the backend dependencies, French localization, encrypted offline sync, platform builds, signing and independent security/clinical review have all passed.
