# Platform Super Admin — current prototype

## Purpose and boundary

The platform administrator manages the SaaS service itself, not an individual clinic's clinical workspaces. Platform identity is separate from clinic staff identity and uses the signed `platform_admin` role plus the reserved all-zero `clinic_id` value. Every authenticated platform request revalidates that the PlatformAdmin row is still active.

The control plane returns clinic directory metadata, aggregate active-account counts, subscription metadata and platform audit entries. It has no route for opening patient records, visits, odontograms, clinical notes, medical alerts, images, invoices or payment records. Do not add those fields to platform DTOs.

## Current capabilities

- Separate platform-admin login.
- Platform overview: total/active/suspended clinics, active staff count, current/active/trial subscriptions and active plans.
- Clinic directory with status, seat limit, aggregate active staff count and current plan summary.
- Create a clinic and its first owner account in one serializable database transaction.
- Suspend/reactivate clinics with a required reason and platform audit event.
- Create/update/activate/deactivate subscription plans priced in MRU.
- Assign active plans to clinics as active or trial subscriptions.
- Preserve subscription history and snapshot monthly MRU price and account limit at assignment time.
- Cancel a current subscription with a required reason; existing staff accounts remain active, and new staff provisioning falls back to a one-account (owner-only) limit.
- Platform audit view.

## API contract

All routes except platform login require the `platform_admin` policy.

| Method | Route | Purpose |
|---|---|---|
| POST | `/api/v1/platform/auth/login` | Separate platform login |
| GET | `/api/v1/platform/overview` | Aggregate metrics |
| GET | `/api/v1/platform/clinics` | Metadata-only clinic list |
| POST | `/api/v1/platform/clinics` | Create clinic + owner |
| POST | `/api/v1/platform/clinics/{id}/suspend` | Suspend with reason |
| POST | `/api/v1/platform/clinics/{id}/reactivate` | Reactivate with reason |
| GET/POST | `/api/v1/platform/plans` | Read/create plans |
| PUT | `/api/v1/platform/plans/{id}` | Update plan and active flag |
| GET | `/api/v1/platform/subscriptions` | Current and historical assignments |
| PUT | `/api/v1/platform/clinics/{id}/subscription` | Assign plan |
| POST | `/api/v1/platform/subscriptions/{id}/cancel` | Cancel current assignment |
| GET | `/api/v1/platform/audit` | Platform audit metadata |

## Domain rules

- Currency is MRU (new Mauritanian ouguiya); amounts are stored as `numeric(18,2)`.
- Plan code: lowercase slug, 2–32 characters; plan name up to 120 characters; description up to 500.
- Monthly price: 0 to 100,000,000 MRU, at most two decimal places.
- Seat limit: 1–500 active staff accounts.
- New clinic owner password: 12–256 characters; only a password hash is stored.
- Each clinic may have at most one current subscription. A filtered unique PostgreSQL index enforces this.
- When a plan is assigned, its price and max-user limit are copied into the subscription row. Editing a plan later affects new assignments, not existing subscriptions.
- Replacing a subscription closes the previous row as `replaced`; cancellation closes it as `cancelled`. History is not deleted.
- A cancelled subscription does not delete or deactivate staff. The clinic's future account-provisioning limit becomes one.

## Provisioning and migration

Development schema bootstrap adds the plan tables when `DENTAL_DEMO_SCHEMA=true`. For a persistent or production database, review and apply `infra/migrations/20261122_platform_subscription_management.sql` only after a verified backup. Do not assume the development bootstrap is a production migration system.

The initial platform admin is still bootstrapped through the existing development-only `--bootstrap-platform-admin` command. Production provisioning, MFA, recovery, password rotation and an independent tamper-resistant audit archive are not complete.

## Security boundary still required before production

The current prototype enforces platform-vs-clinic separation in signed JWT roles, API authorization policies, Finbuckle query filters and response DTOs. It still uses the application's shared PostgreSQL connection role. This is **not equivalent** to Kulvar's separate database-role boundary. A database compromise or future unsafe query using IgnoreQueryFilters could bypass the intended metadata-only API surface.

Before production, create separate least-privilege database roles/connections (or tightly scoped security-definer views/functions) so the platform process can read/write only clinic directory, plans, subscriptions and platform audit metadata, and can obtain active-seat aggregates without direct access to staff identity fields or clinical tables. Add negative PostgreSQL privilege tests for patient, visit, note, image, invoice and payment tables.

## Explicit limitations

- No payment provider is connected. Plan assignment is an administrative entitlement action, not a payment.
- No card collection, bank transfer reconciliation, recurring charges, invoices, tax, proration, refunds or automatic renewal.
- No scheduled trial expiry, grace-period processing or automatic suspension. Status changes are currently manual.
- Clinic creation does not send an invitation email. The operator enters the first owner's temporary password and must deliver it out of band. Email delivery, first-login password change and password reset are not implemented.
- No public signup or self-service clinic provisioning.
- The platform UI is currently a Flutter view inside the existing application, not a separate React web portal.
- Production DB-role separation, deployment secrets, TLS, backups, legal/privacy approval and independent penetration testing remain release gates.

## Kulvar source handling

Kulvar was used as a workflow reference only. Its uploaded archive has no root project LICENSE; only dependency notices were present. No Kulvar source files or React UI were copied. Its simulated TRY payment provider was deliberately excluded.


## PostgreSQL boundary

The `SubscriptionPlans` catalogue and `ClinicSubscriptions` history use FORCE RLS with platform-admin-only permissive and restrictive policies. Clinic sessions cannot query or mutate these relations. Apply `20261122_platform_subscription_management.sql` and then `20261122_postgres_rls_subscription_tables.sql` after the base tenant RLS migration and before starting the API. Clinic provisioning inserts the clinic directory row under a signed platform context, then switches the same transaction to the new clinic context to insert its owner; global email uniqueness uses the exact-email authentication lookup rather than an RLS-bypassing query.
