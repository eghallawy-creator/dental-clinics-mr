# Review of ten user-supplied OSS archives — 2026-11-21

Status: **research and prototype integration**, NOT medical production. The
archives were inspected for repository identity, licenses, README capabilities
and direct compatibility with this .NET 10 / PostgreSQL / Flutter project.
Do not vendor the source zips into this application.

| User archive | Source / license found inside the archive | Proposed role | Current result |
| --- | --- | --- | --- |
| `refine(1).zip` | Refine / MIT | Optional separate React operator portal | Deferred; current Super Admin interface is a Flutter view in the existing app, and no separate web portal is deployed |
| `Finbuckle(1).MultiTenant` | Finbuckle.MultiTenant 10.1.3 / Apache-2.0 | Stronger .NET multi-tenant middleware and query filters | Superseded by the reviewed published .NET 10-compatible Finbuckle 10.2.0 packages, now integrated with signed-claim tenant resolution and EF global filters; source archive itself was not vendored |
| `flutter secure storage(1).zip` | flutter_secure_storage 11.2.0 / BSD-3-Clause | OS-provided mobile/desktop secret store | **Integrated as pinned pub.dev dependency in an opt-in synthetic-only device-key lab**; no PHI key or JWT refresh token stored |
| `restic(1).zip` | restic / BSD-2-Clause | Encrypted backup of encrypted exports/object attachments | **Integrated as an opt-in local synthetic fixture backup/restore drill**, requiring upstream restic executable; no PHI backed up |
| `erpnext.zip` | ERPNext / GPL-3.0 | Accounts, inventory, purchases, MRU/MRO reporting | Architecture reference only; if needed, connect an independently hosted service by API after license/commercial review |
| `killbill(1).zip` | Kill Bill / Apache-2.0 | Multi-clinic subscription billing & recurring payments | Not installed; lacks a verified Mauritanian payment-gateway integration for our case |
| `Viewers(1).zip` | OHIF Viewers / MIT | DICOMweb clinical X-ray visualization | Not installed; DICOM PHI, de-identification, access, transport and medical validation must be designed first |
| `tusdotnet(1).zip` | tusdotnet / MIT | Resumable large medical-file uploads in ASP.NET | Not installed; need encrypted/object storage, strict upload auth/size controls, media scanning and orphan cleanup before real images |
| `pgbackrest(1).zip` | pgBackRest 2.60.1 / MIT | PostgreSQL physical backups + WAL-based point-in-time restore | Not installed; must provision and rehearse backup + restore for dedicated DB server, configure encryption/storage/retention |
| `openiddict-core.zip` | OpenIddict / Apache-2.0 | OIDC/OAuth2 authorization, secure sessions and API validation | Not installed; existing demo JWT auth cannot safely be replaced without migration, MFA and revocation design |

## Safe work now included

### 1. flutter_secure_storage

- `apps/clinic_app/pubspec.yaml` pins `flutter_secure_storage: 11.2.0`.
- `apps/clinic_app/lib/synthetic_device_key_vault.dart` implements a small
  wrapper around the platform secure-store API and an isolated versioned
  test key. The cryptographic 32-byte random key is generated once, never
  returned, never logged, validated when reused, and read back after writing.
- `apps/clinic_app/lib/offline_demo_page.dart` adds explicit Arabic controls
  to create/verify/delete **only that demo key**. No camera, login tokens,
  offline patient files or passwords use this key.
- `apps/clinic_app/test/synthetic_device_key_vault_test.dart` verifies
  creation, idempotence, deletion, invalid key detection, unavailable provider
  and failed persistence, using a fake provider.
- **Fail-closed policy:** web is explicitly unsupported by this demo; platform
  storage errors do not fall back to plain preferences, files or Drift.
  This does **not** make our current SQLite/PowerSync cache encrypted.

### 2. restic

- `scripts/drill_restic_synthetic.sh` runs only with
  `DENTAL_RESTIC_DRILL_CONFIRM=SYNTHETIC_ONLY`.
- It generates its own temporary, non-patient data and an ephemeral password;
  calls the upstream restic binary on a local repository, checks integrity,
  restores the snapshot, verifies the restored bytes, and removes all temp files.
- `.github/workflows/restic-synthetic.yml` tests guard + install + restore.
- **It does not back up the real PostgreSQL database or clinical attachments.**

## Prerequisites before real patient data or production

1. Legal basis/consent, Mauritanian privacy and retention review; per-clinic
   access, audit, breach response, device enrollment, revocation and MFA.
2. Centralized secret management and encrypted object storage; full image
   pipeline including EXIF/DICOM PHI checks and content validation.
3. PostgreSQL backup design: pgBackRest on the database host, encrypted
   external repository, WAL archiving, access-scoped keys, 3-2-1 retention
   strategy and **successful restore to a clean isolated machine**.
4. App attachment backups: restic encryption plus keys stored offsite,
   independent restore drills and integrity/RPO/RTO evidence.
5. Production EF Core migrations and rollback; observability; release signing;
   offline SQLite key rotation, session revocation and conflict resolution.
6. Explicit owner review of every pull request. **Never merge to main or
   deploy patient-facing features without approval.**

### Suggested evaluation order

Tenant isolation (Finbuckle audit) → real-world secrets and auth design
(OpenIddict) → DB and file backup design (pgBackRest + restic) → secure
upload (tusdotnet) → DICOM viewer (OHIF) → owner admin UX (Refine) →
accounting interoperability (ERPNext) → subscription system (Kill Bill).

Links to original projects:
- https://github.com/refinedev/refine
- https://github.com/Finbuckle/Finbuckle.MultiTenant
- https://github.com/juliansteenbakker/flutter_secure_storage
- https://github.com/restic/restic
- https://github.com/frappe/erpnext
- https://github.com/killbill/killbill
- https://github.com/OHIF/Viewers
- https://github.com/tus/tusdotnet
- https://github.com/pgbackrest/pgbackrest
- https://github.com/openiddict/openiddict-core

License files in the supplied archive are the authority for all redistributed
third-party code. They require preservation/notice as applicable; a later
commercial and security review is mandatory.


## Addendum — Kulvar reference archive (2026-11-22)

The additional user-supplied multi-tenant-saas-platform.zip was inspected. It is the Kulvar ASP.NET Core 10 / EF Core 10 / PostgreSQL / React 19 SaaS reference. The archive includes platform metadata, tenant lifecycle, plan/subscription workflows and operator audit examples. Its own project root has no LICENSE file; THIRD-PARTY-NOTICES.md covers third-party dependencies only. No Kulvar source code or UI was copied.

Dental Clinics MR implemented original equivalents inside the existing .NET 10 + Finbuckle + PostgreSQL backend and Flutter platform-admin screen:
- MRU plan catalogue with monthly price and active account limit.
- Clinic provisioning with a first owner account.
- Manual plan assignment and subscription history snapshots.
- Cancellation with audit and an owner-only new-seat fallback.
- Metadata-only platform responses; no patient/clinical data and no payment gateway.

Kulvar's simulated payment provider (TRY), demo mailbox, and React application were not adopted. Real payment collection, recurring billing, invoicing, tax, refunds and automated subscription expiry remain out of scope.
