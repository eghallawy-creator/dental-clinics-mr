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

- POST /api/v1/sync/token, available only over HTTPS to an authenticated
  active clinic staff identity with an active, enrolled device. Unbound sync
  tokens are rejected.
- A separate RSA-3072 private key mounted read-only at DENTAL_SYNC_RSA_PRIVATE_KEY_PATH, with a versioned DENTAL_SYNC_KEY_ID.
- A five-minute RS256 token with aud=dental-powersync, a versioned kid,
  explicit iat and exp, and scope clinic_sync:read.
- Signed JSON parameters clinic_id and role for the Service stream rules.
- A unit test and black-box API smoke checks for signature, expiry, scope and
  two-clinic separation.

The Service config resolves the API's public JWKS URI at /api/v1/sync/jwks.
The API returns only the RSA modulus and exponent; the private PEM remains in
an API-only secret mount and is never copied into the PowerSync container.

## Read replication boundaries

infra/powersync-clinical/sync-config.yaml.example contains role-filtered
streams for the current clinic-owned entities. Every stream is filtered by
the signed clinic parameter. The dentist-resource and chair streams project only IDs, names and active
status; the client can filter inactive resources for new bookings while still
resolving historical appointments. The billing patient stream projects only
patient IDs and names. Platform administration, audit metadata and
synthetic image bytes are excluded.

The queries use the current EF Core table and column names (quoted PascalCase).
Every source table has an explicit lowercase SQL alias (for example, `FROM "Patients" AS patients`) so the PowerSync sync-protocol table name matches the Flutter SQLite schema. The same alias is used by the accountant-only patient-name stream; it does not create a second local patient table.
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
A chunked AES-256-GCM backup/restore helper is now implemented for the
already-encrypted SQLite file. It derives a separate backup key from the
database key, authenticates each chunk with the complete version-2 header and chunk position/length,
rejects tampering and wrong-clinic restores, and writes through temporary files.
Synthetic tests cover multi-chunk backup, new-device recovery, ciphertext tampering and header-altered truncation. Version-1 laboratory backups are intentionally rejected; no production migration is implied.
The helper is not yet connected to backup UI/scheduling or platform-specific
restore drills.

The recovery-code presentation flow, key rotation, platform hardening and
production backup/restore orchestration are not yet integrated.

Trusted-device and offline-lease foundations are now present:

- Each clinic/user/role identity on an installation has a separate random
  256-bit device proof key in OS secure storage. It is distinct from the scoped
  SQLite key and is not included in the database recovery bundle.
- POST /api/v1/devices/register sends the proof key over HTTPS; the API stores
  only an AES-256-GCM encrypted envelope using the separate
  DENTAL_DEVICE_SECRET_ENCRYPTION_KEY. The database row binds the envelope to
  its clinic and device ID through authenticated associated data.
- POST /api/v1/devices/offline-lease requires an HMAC proof from that device.
  Its timestamp is monotonic and consumed once to prevent request replay.
- The API issues an RS256 offline lease using a server-only private key, with a 12-hour maximum lifetime, clinic/user/device/role
  claims and a narrow offline write scope. Owner, dentist and reception roles
  may create/update patients offline; assistant and accountant leases are read-only.
- Separate PowerSync download credentials are short-lived (5 minutes), RS256-signed
  by the server's private key, device-bound, and verifiable through the public JWKS
  endpoint. The private key is permission-checked and never returned by the API.
- Device registration/list/revocation, offline-lease issuance, PowerSync token
  issuance and clinical upload requests reject non-HTTPS transport outside
  Development loopback. Bearer-token, lease and clinical sync responses are
  marked `Cache-Control: no-store`.
- The Flutter OfflineLeaseVerifier validates signature, device, user, clinic,
  role, scope and expiry without a network connection. ClinicalOfflineDatabase
  now requires an authorization callback before opening the encrypted file.
- Clinic owners can list and revoke trusted devices. Revocation blocks future
  lease renewals and device-bound PowerSync tokens. A lease already issued to a
  disconnected device remains valid until its expiry (at most 12 hours); remote
  revocation cannot take effect while that device is offline.

A ClinicalSyncSession coordinator provides startOnline/startOffline,
lease-gated opening, pause/resume and logout helpers. These are library components
exercised with generated synthetic fixtures. **The main Flutter login,
restore/logout flow and patient/appointment/invoice screens remain online-only.**
`main.dart` does not instantiate ClinicalSyncSession or connect the clinical
PowerSync database. No build define enables offline clinical UI in this revision.
Patient-only queued writes and conflict preservation are connector foundations,
not a completed end-to-end clinical workflow.

Offline lease verification requires an independently provisioned
`OFFLINE_LEASE_PUBLIC_JWK` build define containing the server public RSA JWK
(`kty=RSA`, `alg=RS256`, `use=sig`, versioned `kid`, `n`, `e`). The app refuses
an absent/invalid pin and never accepts a public key supplied by a lease token
or API response. Device HMAC secrets prove enrollment possession only; they
cannot issue or extend an offline lease. Rotate the server key through a reviewed
app/pin rollout; existing builds intentionally reject an unknown signing key.

Hardware-backed key protection where available, key rotation,
safe migration, secure deletion and production encrypted backups remain
required before actual patient data is stored locally.

## Release gates

- [ ] Obtain a successful CI run for the 12-stream PostgreSQL/two-clinic/five-role test.
- [ ] Validate the example YAML with the pinned PowerSync Service runtime.
- [x] Add the Flutter synced schema, encrypted SQLite opening and local conflict table (synthetic tests only).
- [x] Add OS secure-storage key generation and AES-256-GCM recovery-bundle foundation (synthetic tests only).
- [x] Add patient-only transactional uploads, replay receipts and stale-version conflict preservation.
- [x] Add ClinicalSyncSession coordinator for online/offline start, lease gating, connector setup, pause/resume and logout cleanup.
- [ ] Wire ClinicalSyncSession into the main login/restore/logout lifecycle and verify session locking across background/resume and network changes.
- [ ] Extend API upload support to all other writable clinical domains.
- [x] Add trusted-device registration, encrypted device-secret storage, 12-hour server-signed RS256 offline leases, one-time proof timestamps and owner revocation API.
- [x] Add local lease verification and require an authorization callback before opening the encrypted clinical database.
- [ ] Connect device registration, lease renewal, logout lease clearing and authorization-failure disconnect to the main Flutter app lifecycle.
- [ ] Add immediate remote-revocation notification; an already-issued offline lease remains usable only until its bounded 12-hour expiry while the device is disconnected.
- [ ] Add recovery-code UX, key rotation and secure database migration/deletion.
- [ ] Test interrupted sync, partial upload, duplicate delivery and two-device edits.
- [ ] Validate encrypted release builds on Android, iOS and Windows.
- [x] Add chunked AES-256-GCM encrypted backup/restore helper and synthetic multi-chunk/tamper tests.
- [ ] Connect backup helper to UI/scheduling and run production Android/iOS/Windows restore and key-recovery drills.
- [ ] Complete independent security, clinical and Mauritanian data-protection review.

No production clinical data or production deployment is permitted until all
release gates are closed.
