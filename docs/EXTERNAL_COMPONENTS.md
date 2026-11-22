# Decisions for user-supplied source archives and platform references

This file records what was selected from the supplied ZIP archives and what was
intentionally deferred. No upstream repository was copied wholesale into this
product. Prefer package references or replaceable services, retain license
notices, pin versions, and run security and compatibility checks before upgrades.

## Adopted in this feature branch

| Source archive | Adopted component | Why / boundary |
|---|---|---|
| flutter secure storage.zip | flutter_secure_storage 11.2.0 and DentalSessionStore | Stores only the 30-minute JWT access token and API base URL in OS-backed secure storage. Startup revalidates /api/v1/me; logout/401 clears it. This does not encrypt SQLite or implement refresh tokens. Requires Dart >=3.8. |
| powersync-service.zip | Official PowerSync Service image pinned to 1.29.1 in the isolated lab | The supplied source reports service package version 1.29.1. Only the fake-events lab is enabled; no clinic tables or real user credentials are connected. The container port mapping follows the upstream image README. |
| pgbackrest.zip | Backup/restore runbook and configuration template | Use pgBackRest for PostgreSQL physical backups and WAL. Not installed in the development Compose stack; no active production backup exists. |
| restic.zip | File-backup runbook | Use Restic for approved file-store/export backup, not for a live PostgreSQL data directory. No repository or secret is configured. |
| Finbuckle.MultiTenant | Finbuckle.MultiTenant.AspNetCore + EntityFrameworkCore 10.2.0 | Resolves only the signed JWT clinic_id claim, validates it against the Clinic directory, and adds EF Core global tenant filters to 13 clinic-owned entities. Finbuckle's string TenantId is converted to/from the existing PostgreSQL ClinicId UUID column, so no second tenant column is introduced. CI and security review remain release gates. |

## Deliberately deferred

| Source archive | Decision | Reason to defer |
|---|---|---|
| Finbuckle.MultiTenant source archive | Do not vendor the uploaded HEAD tree | The supplied HEAD targets .NET 11 and references EF Core 11. The app uses the published .NET 10 compatible 10.2.0 packages instead; no upstream source tree was copied. |
| refine.zip | Defer a separate React admin portal | The current platform-admin surface is already integrated into the Flutter app. A second web portal would duplicate the UI before a deployment/domain decision. Revisit Refine only if a browser-only operator portal is required. |
| tusdotnet.zip | Defer upload endpoint | No approved object store, file metadata/ownership model, malware scanning, MIME allowlist or retention workflow exists. Exposing resumable uploads now could create orphaned or unsafe clinical files. |
| Viewers.zip | Defer OHIF viewer | No DICOMweb/PACS server, DICOM ingestion, de-identification, access policy or radiology workflow is ready. The 124 MB source archive is not copied. |
| killbill.zip | Defer subscription engine | Separate Java service is too heavy before clinic plans, invoices, payment provider integrations and subscription lifecycle are defined. Implement the domain first; evaluate Kill Bill only if requirements justify it. |
| fastlane.zip | Defer release automation | Native Android/iOS project scaffolds and signing identities are not configured. Add Fastlane after the first reproducible mobile builds exist. |

## Additional reference archive: Kulvar multi-tenant SaaS platform

- Source archive: user-supplied multi-tenant-saas-platform.zip; upstream repository: https://github.com/TCoderr/multi-tenant-saas-platform.
- Use: architecture and workflow reference for platform-level clinic metadata, plan catalogue, subscription history, manual plan assignment, operator audit and separation between platform and tenant roles.
- The uploaded archive has no root project LICENSE file. Its THIRD-PARTY-NOTICES.md lists dependency licenses but does not license Kulvar's own source code. **No Kulvar source files, UI, or implementation code were copied.** Dental Clinics MR implements its own endpoints and Flutter screens.
- Deliberately not adopted: Kulvar's fake payment provider, TRY-only currency, demo mailbox, customer/support workflows and its React UI. Our subscription records use MRU and do not claim to collect payments.
- The archive's known-limitations document explicitly describes its provider as simulated; therefore it is not a production billing engine.
- Kulvar uses a separate platform database role to enforce metadata-only access at the database layer. Our current prototype has application-level role/query-filter boundaries on the shared PostgreSQL role; matching that stronger DB-privilege boundary remains a production gate.

## Important implementation limits

- The platform subscription work is an engineering prototype and is not a production release.
- No real patient data, medical images, production credentials or public endpoints are enabled.
- Do not mark encrypted offline medical storage complete: secure token storage is a separate control.
- No merge to main without explicit owner approval.
