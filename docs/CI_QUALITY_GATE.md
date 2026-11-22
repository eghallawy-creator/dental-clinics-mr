# CI Quality Gate — Dental Clinics MR

## Purpose

This repository uses one required CI gate for the four engineering suites requested for the first test-environment stage:

1. .NET 10 backend build and xUnit tests.
2. PostgreSQL 17 service plus synthetic API and tenant-isolation smoke tests.
3. Flutter static analysis and unit/widget tests.
4. Odontogram React/Vite production build plus an HTTP smoke check of the built HTML and JavaScript bundle.

The caller workflow is .github/workflows/ci-quality-gate.yml. It invokes the four reusable workflows and produces one final status check named **CI Quality Gate / ci-gate**. That check fails unless every required suite succeeds.

Feature branches are tested through the pull_request event only; push-triggered runs are limited to main. This avoids running the same four suites twice for every feature-branch commit and conserves the private repository's included compute usage.

## Evidence saved for every run

Each suite uploads a separate artifact even when its test/build step fails:

| Artifact | Evidence |
|---|---|
| backend-ci-results-<run_id>-<run_attempt> | .NET SDK details, restore/build/test logs, TRX test report |
| postgres-api-smoke-<run_id>-<run_attempt> | .NET build, synthetic clinic bootstrap logs, API logs, smoke output, PostgreSQL container diagnostics |
| flutter-ci-results-<run_id>-<run_attempt> | Flutter version/doctor output, dependency resolution, analyzer output, widget/unit test output, generated lockfile |
| odontogram-web-results-<run_id>-<run_attempt> | Node/npm versions, dependency tree, generated lockfile, Vite build, preview HTML, JS bundle and server logs |
| ci-quality-gate-summary-<run_id>-<run_attempt> | Machine-readable JSON and human-readable Markdown with commit, ref, run URL and all four job results |

Artifacts are retained for 14 days. Names include both the workflow run ID and attempt number so retries preserve distinct evidence. All fixtures and credentials used by these jobs are synthetic and CI-only. Never place real patient records, medical images, credentials or production secrets in CI artifacts.

All direct GitHub Actions dependencies are pinned to full commit SHAs rather than mutable tags: checkout v7.0.1, setup-dotnet v6.1.0, setup-node v7.1.0, Flutter action v2.23.0, and upload-artifact v7.0.2. The version labels are comments for maintainers; the SHA is the actual immutable reference.

## Run locally

### Backend

~~~bash
dotnet restore backend/Dental.Api.Tests/Dental.Api.Tests.csproj
dotnet build backend/Dental.Api.Tests/Dental.Api.Tests.csproj -c Release --no-restore
dotnet test backend/Dental.Api.Tests/Dental.Api.Tests.csproj -c Release \
  --logger "trx;LogFileName=backend-tests.trx" \
  --results-directory TestResults
~~~

### PostgreSQL + API smoke

Start a disposable PostgreSQL 17 instance with the same database name/user/password as the workflow, export the CI-only environment variables from .github/workflows/api-smoke.yml, start the API, then run:

~~~bash
python3 scripts/smoke_api.py
~~~

This script creates synthetic clinic records and checks cross-clinic access denial, idempotency and clinical API behavior. Do not point it at a production or patient database.

### Flutter

~~~bash
cd apps/clinic_app
flutter --version
flutter pub get
flutter analyze --fatal-infos
flutter test --reporter expanded
~~~

### Odontogram web

~~~bash
cd apps/odontogram_web
npm install --no-audit --no-fund
npm run build
npm run preview -- --host 127.0.0.1 --port 4173
~~~

Then verify http://127.0.0.1:4173/ and that the generated /assets/*.js bundle returns HTTP 200.

## Important reproducibility gaps

At the time this workflow was prepared, apps/clinic_app/pubspec.lock and apps/odontogram_web/package-lock.json were absent from main. CI therefore resolves dependencies and stores the generated lockfiles in its artifacts, but those generated files are not yet committed. After GitHub-hosted runners are restored, review and commit the lockfiles, then change Flutter to flutter pub get --enforce-lockfile and npm to npm ci.

The Odontogram package currently has no test script. The gate therefore proves TypeScript/Vite production compilation and that the production preview serves the HTML and JS bundle; it does not claim browser-driven interaction coverage. Add a browser E2E suite before treating UI interactions as tested.

Android/iOS emulator and device installation tests are tracked separately in draft PR #47. They are not silently treated as part of this four-suite gate.

## GitHub Actions runner allocation blocker

Recent runs were recorded as failed within seconds with runner_id=0, an empty runner_name, and no executed steps. That is a runner-allocation/control-plane failure: it is not evidence that .NET, Flutter, PostgreSQL or Odontogram tests ran and failed. Do not report these runs as application test results.

### Captured evidence — 2026-11-22

- PR #54 run 45030621197: Flutter, Backend, Odontogram, PostgreSQL and the final ci-gate all ended in approximately 2–3 seconds; each job had runner_id=0 and steps=[].
- PR #47 mobile QA run 45032102091 and the associated PR-check run 45032102158 failed before any test step; downstream platform jobs were skipped because their prerequisite job did not run.
- PR #60 SeaweedFS SSE-KMS/restore run 45032963697 also failed before runner assignment.
- Latest PR #54 run 45033661713 (2026-11-22 14:35 UTC, head `4d0f7ffb56d3118b7b888352db12d77b1a265a17`): all five jobs completed in 3–7 seconds with `runner_id=0`, empty `runner_name`, `runner_group_id=0`, `steps=[]`, and no log URL. The run produced no artifacts.
- Independent PR #61 run 45033071999 (2026-11-22 14:29 UTC): its PostgreSQL smoke job 137240735727 had the same `runner_id=0`, empty runner name and `steps=[]` signature. This shows the symptom is not limited to the new reusable workflows in PR #54.
- Downloading the failed job log returned Azure Blob BlobNotFound. The private job-page annotation is not exposed through the current integration, so the repository owner must inspect the annotation in the GitHub UI.
- GitHub Status reports no incidents for 2026-11-22. This makes a known broad outage less likely, but does not rule out an account-, repository- or runner-pool-specific problem.
- GitHub-hosted runner compute for private repositories draws from the account's included compute usage; additional usage is billed subject to the account's billing and spending controls. Check the current Usage page and payment/spending settings. This is a diagnostic possibility, not a confirmed cause for this repository.

Do not keep rerunning all workflows until the owner has checked the private job annotation, included compute usage, payment method, spending/budget controls and organization runner policy. Preserve the run IDs above for GitHub Support if the account settings do not explain the rejection.

Repository owner actions:

1. Open **Repository Settings → Actions → General**.
2. Confirm GitHub Actions are enabled and the policy permits the required actions and GitHub-hosted ubuntu-latest runners. Check any organization runner-group restrictions.
3. Open **Account Settings → Billing & licensing → Usage** and inspect GitHub Actions compute usage, artifact storage and spending limits. This repository is private; GitHub-hosted runner usage for private repositories depends on the account plan and included usage. Review any charges before increasing a budget.
4. Re-run the CI Quality Gate. Open each job and confirm that **Set up job** and subsequent steps execute on a named runner. If jobs still have no runner and no steps, preserve the run URLs and contact GitHub Support with those diagnostics.
5. Do not change jobs to self-hosted unless a secured self-hosted runner has actually been installed, registered and authorized for this repository.

## Protect main

The repository branch metadata reported protected=false when this branch was prepared. The connected GitHub integration can read repository/branch metadata but cannot change branch-protection settings; a repository owner must apply the rule in GitHub Settings.

After the CI Quality Gate has completed at least once and its check is available:

1. Open **Repository Settings → Branches → Add classic branch protection rule**.
2. Set **Branch name pattern** to main.
3. Enable **Require a pull request before merging**.
4. Enable **Require status checks to pass before merging** and select **CI Quality Gate / ci-gate**.
5. Enable **Require branches to be up to date before merging**.
6. Enable **Require conversation resolution before merging**.
7. Enable **Do not allow bypassing the above settings**.
8. Keep force pushes and branch deletion disabled.
9. Require one approving review only if a separate reviewer is available; do not create a self-approval deadlock for a single-maintainer repository.

This repository is private. A direct GitHub rulesets API check returned HTTP 403 with the message: Upgrade to GitHub Pro or make this repository public to enable this feature. GitHub's protected-branch documentation also limits protection for private repositories to Pro, Team and Enterprise plans. Keep this medical-clinic repository private; upgrade the account plan rather than making the source public. After the plan supports protection, apply the rule in the GitHub UI. The connected integration cannot write branch-protection settings. Do not merge this CI branch or any other draft PR into main without the repository owner's explicit approval.

## Acceptance criteria for this stage

- [ ] Hosted runner allocation works and every job has a real runner name and executed steps.
- [ ] Backend build succeeds and a TRX report is uploaded.
- [ ] PostgreSQL 17 becomes healthy; API smoke and tenant-isolation assertions pass; diagnostics are uploaded.
- [ ] Flutter dependency resolution, analysis and unit/widget tests pass; logs are uploaded.
- [ ] Odontogram production build and HTTP smoke pass; build output is uploaded.
- [ ] The final JSON/Markdown report shows all four suites as success.
- [ ] main has an active branch protection rule requiring the final CI gate.
- [ ] No real patient data or production secrets are used.
