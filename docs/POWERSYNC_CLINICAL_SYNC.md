# PowerSync clinical sync architecture and release gates

## Reviewed upstream components

The uploaded Dart SDK archive contains PowerSync 2.6.2; the uploaded Service
archive contains PowerSync Service 1.29.1 (Apache-2.0). The repeated Service
archive powersync-service(6).zip has the same SHA-256 as the earlier uploads
and introduces no new source revision.

The Flutter SDK package is Apache-2.0 and provides client-side SQLite replication
and encryption configuration. The reviewed package version 2.6.2 declares Dart
SDK ^3.10.0; this branch aligns the app's minimum Dart SDK with that requirement.
Its documented native encryption setup requires SQLite3MultipleCiphers
(sqlite3mc) or SQLCipher. The app now has an encrypted clinical PowerSync schema
for the twelve example streams, plus a local-only conflict table. The schema is
opened with a random 256-bit key held in OS secure storage. Automated tests use
synthetic records only; the app's main login/workflow UI is not yet connected to
this clinical database.

The Service supports Sync Streams (edition 3), PostgreSQL replication and
PostgreSQL bucket storage. It is kept as a pinned runtime component; the
1,600+ file upstream monorepo is not vendored into the clinic application.

## Authentication mismatch found and corrected in this branch

The Service verifier requires signed JWT claims sub, iat, exp and aud. Its
Sync Streams auth.parameter() function reads values from the signed JWT's JSON
parameters object. It does not directly read arbitrary top-level claims such
as the API's clinic_id.

The API's existing 30-minute access token is intended for the Dental API and
is not reused. This branch adds:

- POST /api/v1/sync/token, available only to an authenticated active clinic
  staff identity.
- A separate signing secret, DENTAL_POWERSYNC_JWT_SECRET.
- A five-minute HS256 token with aud=dental-powersync, matching kid,
  explicit iat and exp, and scope clinic_sync:read.
- Signed JSON parameters clinic_id and role for the Service stream rules.
- A unit test and black-box API smoke checks for signature, expiry, scope and
  two-clinic separation.

The Service config example uses a static HS256 JWK. The JWK k value must be
Base64URL-encoded from the exact UTF-8 bytes of the separate signing secret.

## Read replication boundaries

infra/powersync-clinical/sync-config.yaml.example contains role-filtered
streams for the current clinic-owned entities. Every stream is filtered by
the signed clinic parameter. The dentist-resource and chair streams project only IDs, names and active
status; the client can filter inactive resources for new bookings while still
resolving historical appointments. The billing patient stream projects only
patient IDs and names. Platform administration, audit metadata and
synthetic image bytes are excluded.

The queries use the current EF Core table and column names (quoted PascalCase).
They remain examples until verified against a PostgreSQL database built from
reviewed migrations. The repository currently does not have a production
migration baseline.

## Writes remain behind the ASP.NET Core API

PowerSync's Service is not a replacement for the Dental API. The client upload
callback must send queued CRUD operations to authenticated .NET endpoints.
Those endpoints must enforce the same clinic/role checks, validation,
idempotency, optimistic concurrency and audit requirements as online writes.
The app must never write directly to PostgreSQL using mobile-held credentials.

This branch now includes a PowerSyncBackendConnector for the reviewed SDK:
downloads request the separate five-minute PowerSync JWT, while uploads use the
normal API access token. The first authenticated upload endpoint is deliberately
limited to patient create/update operations. PostgreSQL stores tenant-scoped
receipts keyed by PowerSync client ID and operation ID, so retrying a committed
upload cannot apply it twice. Patient updates use the previous version recorded
by PowerSync and return the current server row on a stale-version conflict.
The Flutter connector saves every rejected operation and its server response in
the encrypted local-only sync_conflicts table before completing that CRUD
transaction. Visits, appointments, billing, alerts, odontogram, treatment-plan
and laboratory mutations remain read-only from the offline upload protocol
until their own domain validation and conflict policies are implemented.

## Offline encryption and authorization

The clinical database now uses PowerSync EncryptionOptions with the native
sqlite3mc build. ClinicalDeviceKeyVault creates a random 256-bit database key
and installation ID in OS secure storage; it fails closed if an encrypted
database exists but its key is missing. It can create an AES-256-GCM encrypted
recovery bundle protected by a separate high-entropy recovery code. Restoring
the bundle restores the database key but creates a new installation ID. Tests
cover wrong/tampered recovery codes and encrypted database backup-file reopen.
The recovery-code presentation flow, key rotation, platform hardening and
production backup/restore orchestration are not yet integrated.

Before storing actual patient data locally, the key-vault foundation must be
connected to the authenticated app lifecycle and validated on each target OS.
Hardware-backed protection where available, key rotation, safe migration,
secure deletion and production encrypted backups are still required. Offline
access also needs a signed, device-bound lease with a bounded expiry. A five-minute sync JWT alone is not an offline authorization
lease. The API stops issuing new tokens after staff deactivation or clinic
suspension, but an already-open replication connection may need an explicit
disconnect/re-authentication path; offline access must remain bounded by the
separate lease while the device is disconnected.

## Release gates

- [ ] Obtain a successful CI run for the 12-stream PostgreSQL/two-clinic/five-role test.
- [ ] Validate the example YAML with the pinned PowerSync Service runtime.
- [x] Add the Flutter synced schema, encrypted SQLite opening and local conflict table (synthetic tests only).
- [x] Add OS secure-storage key generation and AES-256-GCM recovery-bundle foundation (synthetic tests only).
- [x] Add patient-only transactional uploads, replay receipts and stale-version conflict preservation.
- [ ] Connect the clinical database and connector to the Flutter app lifecycle.
- [ ] Extend API upload support to all other writable clinical domains.
- [ ] Implement signed offline leases, trusted-device registration and revocation.
- [ ] Add recovery-code UX, key rotation and secure database migration/deletion.
- [ ] Test interrupted sync, partial upload, duplicate delivery and two-device edits.
- [ ] Validate encrypted release builds on Android, iOS and Windows.
- [ ] Run production encrypted backup/restore and key-recovery drills.
- [ ] Complete independent security, clinical and Mauritanian data-protection review.

No production clinical data or production deployment is permitted until all
release gates are closed.
