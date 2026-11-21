# Kulvar platform-control pattern — Dental Clinics MR adaptation

Status: **implemented as a review-branch prototype; not production-approved**.

## Source review

Reference archive: [TCoderr/multi-tenant-saas-platform](https://github.com/TCoderr/multi-tenant-saas-platform).

The archive was inspected for its platform-operator boundary, tenant lifecycle controls,
metadata-only clinic/company directory, audit trail and billing-operation workflow.
Its README identifies the source owner, but the archive does not include a project
license file. **No Kulvar source code, UI, database schema or migration was copied.**
This branch contains an independent implementation of the selected patterns.

## What was adapted

| Kulvar concept | Dental Clinics MR implementation |
|---|---|
| Platform operator role | Separate `platform_admin` role and `PlatformAdmins` credential table |
| Operator-only login | `POST /api/v1/platform/auth/login`; signed JWT with platform scope |
| Metadata-only tenant directory | `GET /api/v1/platform/clinics`; clinic name/status/dates/account limit and aggregate active-staff count only |
| Platform overview | `GET /api/v1/platform/overview`; clinic and active-account totals |
| Suspend/reactivate tenant | Explicit lifecycle endpoints with required reason and optimistic version check |
| Platform audit | `PlatformAuditEvents`; actor, clinic ID, action, reason and timestamp |
| Revalidate operator account | Active platform-admin row checked on every authenticated request |
| Tenant isolation | Finbuckle still resolves clinic identity from signed JWT; platform token uses the reserved all-zero tenant ID |

## Security boundaries

- Platform-admin tokens carry `scope=platform`, role `platform_admin` and the reserved
  all-zero tenant ID. The tenant store recognizes that exact sentinel; it does not map
  to a Clinic row. The Finbuckle filter therefore exposes no clinic-owned staff,
  patient, visit, invoice, image or clinical-alert rows to platform requests.
- Platform routes return clinic-directory metadata and aggregate counts only.
- One explicit cross-clinic query remains: active staff are grouped and counted for
  the clinic directory. It uses `IgnoreQueryFilters()` and projects only tenant key
  plus count; it never returns staff identities or roles.
- Clinic suspension blocks existing staff requests at the authentication revalidation
  middleware and prevents new clinic login. Reactivation requires a separate
  platform-admin action and reason.
- Every lifecycle change and its audit event are saved in one EF Core save operation.
- Clinic owner/staff roles cannot call platform endpoints. Platform admins cannot
  call clinic endpoints because their role is not a clinic role and their tenant
  context is the reserved empty GUID.

## Deliberately not ported

- Kulvar's customer/support-ticket domain and React interface: this product is a
  Flutter dental-clinic application.
- Kulvar's simulated billing provider, Turkish Lira pricing, fake refunds and
  payment webhook flow: Dental MR uses MRU and does not yet have a production
  subscription/payment design. No simulated payment code was imported.
- Kulvar's deployment stack, PostgreSQL role model and background workers: these
  require a separate architecture review against the current application and its
  existing PostgreSQL schema.

## Current limitations and release gates

- This repository is still an engineering prototype. Do not use real patient data.
- Platform-admin provisioning is a one-time Development-only CLI bootstrap;
  production identity provisioning, MFA, recovery, rotation and break-glass policy
  are not implemented.
- The SQL file under `infra/migrations/` is an additive draft. The project still
  needs a reviewed migration baseline, schema-drift checks and a tested rollback/
  restore plan before production use.
- The platform audit table is application-level audit, not tamper-proof WORM storage.
- No production billing, subscription plans, invoices for clinic subscriptions,
  provider integration or payment reconciliation is included.
- CI and PostgreSQL smoke tests must pass on the latest branch head. Independent
  security and legal review remain mandatory before any deployment or real data.

## Development-only setup

Set unique synthetic values in the environment, then run:

```bash
dotnet run --project backend/Dental.Api -- --bootstrap-platform-admin
```

Required variables: `DENTAL_PLATFORM_ADMIN_EMAIL` and a unique
`DENTAL_PLATFORM_ADMIN_PASSWORD` of at least 16 characters. The command refuses
to reset an existing account and exits without starting the API.
