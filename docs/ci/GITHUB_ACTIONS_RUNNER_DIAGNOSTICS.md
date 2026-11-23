# GitHub Actions runner startup incident — diagnostic record

Incident scope: PR #71 (`feature/distributed-object-storage-foundation`) and its Backend CI, API smoke/tenant isolation, Flutter client tests, and interactive odontogram workflows.

## Observed evidence (2026-11-23)

- Latest observed runs: Backend CI `45091267081`; API smoke `45091267073`; Flutter `45091267144`; odontogram `45091267091`.
- Each run completed with conclusion `failure`.
- Each job response contains no step summaries (`steps: null`); no checkout/setup/build/test step is reported.
- Downloading logs for Backend CI job `137421117133` and API smoke job `137421116658` returns GitHub `BlobNotFound`.
- Re-running failed jobs has produced the same early failure pattern in previous attempts.
- This evidence does not identify a source-code compilation/test failure. It is consistent with a runner/job initialization or Actions service/entitlement issue, but the exact cause is not established.

## Repository workflow review

- Backend CI uses `ubuntu-latest`, checkout v4, setup-dotnet v4, .NET 10, restore, build and test.
- API smoke uses `ubuntu-latest`, PostgreSQL 17 service container, setup-dotnet v4, a synthetic Development API bootstrap and tenant-isolation smoke script.
- Odontogram web CI uses `ubuntu-latest`, checkout v4, setup-node v4 / Node 22, npm install and build.
- Workflow permissions request only `contents: read`; no privileged write permission is required by these build/test jobs.

## Owner-side checks required

1. Open repository Settings -> Actions -> General. Confirm Actions are enabled for the repository and organization policy permits the workflows/actions used.
2. Check the repository owner's Actions usage/billing and spending limit, if applicable to the plan. Confirm hosted runner minutes are not exhausted or blocked.
3. Check organization runner groups and repository access if the workflows are configured to use organization-managed runners; these workflows currently specify GitHub-hosted `ubuntu-latest`.
4. Check GitHub Status for Actions incidents at the time of a new run.
5. Trigger one minimal workflow on the default branch with a single `echo runner-started` step. If it also fails before producing a step/log, preserve the run URL and contact GitHub Support with run IDs and timestamps.
6. Once runner startup works, re-run PR checks. Only then diagnose any actual restore/build/test errors from their logs.

## Safety and release gate

- Do not merge PR #71 while required checks are failing or unavailable.
- Do not infer that CI passes because no step log exists.
- Do not use production credentials, patient data, or production infrastructure to diagnose runner startup.
- The owner-side settings/billing/status checks above cannot be performed by repository file edits; they require authorized access to repository/organization settings and billing.

Incident status: unresolved; code changes remain unvalidated by CI.