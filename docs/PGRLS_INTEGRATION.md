# pgrls integration — PostgreSQL clinic isolation

## What is integrated

The uploaded `pgrls 0.57.1` source archive was reviewed under its MIT license.
The application does not vendor the 755-file upstream tree. CI installs the
pinned PyPI package `pgrls==0.57.1` and audits the disposable PostgreSQL 17
database after the core clinic RLS migration, platform subscription RLS migration and synthetic tenant bootstrap.

- `pgrls lint` inspects the live PostgreSQL catalog and emits SARIF + Markdown.
- `pgrls verify --mode anon` asks Z3 to prove that an unauthenticated caller
  cannot read protected rows.
- `pgrls verify --mode cross-tenant` asks Z3 to prove that a clinic cannot
  read another clinic's rows.
- `pgrls verify --mode write` asks Z3 to prove that a clinic cannot insert,
  update or delete another clinic's rows.
- `pgrls verify --mode escalation --probe` checks whether a low-trust role can
  reach an RLS-exempt table owner through role membership, then attempts the
  same role path against the live disposable PostgreSQL database.
- `pgrls verify --mode reachability` checks that an anonymous caller cannot
  reach protected rows indirectly through a definer view.
- `pgrls.toml` declares `ClinicId` as the project tenant discriminator and
  allowlists only `public.DentalRlsSecrets` from the generic no-RLS table rule.
  That table contains the HMAC key, is not clinic data, and is not readable by
  `dental_app`.

The verifier receives `public.dental_current_clinic_id` as the custom auth
function. Its output is abstracted as the authenticated clinic identity in the
cross-tenant/write proof. This proves the policy predicate relative to that
trusted helper; Z3 does not prove the .NET HMAC implementation or secrecy of
the signing key. Those are covered separately by the HMAC-aware direct
PostgreSQL tests. The verifier's output is retained as a CI artifact.

## Why the upstream pytest fixture is not used directly

The upstream `pgrls.testing` fixture assumes PostgREST's
`request.jwt.claims` GUC and role-switching convention. This application
instead requires three transaction-local settings
(`app.clinic_id`, `app.actor_role`, `app.clinic_signature`) and validates
them with an HMAC key unavailable to `dental_app`. Using the upstream fixture
unchanged would test the wrong authentication boundary.

The existing `scripts/smoke_rls.py` therefore remains the live, HMAC-aware
PostgreSQL integration test. It uses synthetic clinics and verifies:

- the runtime role cannot bypass RLS or create schema objects;
- no tenant context and invalid HMAC context fail closed;
- clinic A cannot read clinic B's patient;
- writes stamped for another clinic are rejected;
- composite foreign keys prevent cross-clinic clinical references;
- transaction-local context does not survive commit;
- platform identity, plan and subscription tables reject clinic-owner access;
- a signed platform context can insert a first clinic owner without gaining Staff read access.

The startup guard independently checks that the permissive policy targets
exactly `dental_app` and the trusted `dental_migrator` bootstrap/migration role,
plus the PUBLIC restrictive floor on every protected relation. The direct
catalog assertion explicitly includes both subscription tables. The API role
remains `dental_app` only.

## Interpretation and limits

A `LEAK` from `pgrls verify` fails CI. The proof is scoped to the
`ClinicId` tenant axis and the supplied auth helper. Platform control-plane
tables use a separate platform-admin predicate; any `UNVERIFIED` result for
those tables must be reviewed alongside the direct platform-role smoke test
and `RlsStartupGuard`. CI does not use `--strict` until those separate
control-plane predicates have an explicit verifier model.

The linter is configured to fail on error-severity findings. Lower-severity
findings remain visible in the Markdown/SARIF artifacts for review. In
particular, SEC016 for the NOLOGIN `dental_auth_definer` BYPASSRLS function
owner and SEC029 for the trusted `dental_migrator` SET ROLE path are intentional
privileged-role findings; the runtime `dental_app` role must never receive that
membership. Neither
static analysis nor synthetic tests replace independent penetration testing,
a production migration rehearsal, restore drills, privacy/legal review, or
explicit release approval.

No real patient data or production database is used by this workflow.
