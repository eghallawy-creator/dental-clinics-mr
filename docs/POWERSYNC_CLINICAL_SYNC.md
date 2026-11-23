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
opened with a random 256-bit key held in OS secure storage. The Flutter login,
restore, logout and foreground/background lifecycle are connected to the
clinical session coordinator when POWER_SYNC_ENDPOINT is configured. Automated
tests use synthetic records only; no device-level clinical acceptance run has
been completed.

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

## HTTPS termination and trusted reverse proxies

Device registration, offline-lease issuance, PowerSync token issuance and
clinical upload all require an HTTPS request outside Development loopback.
If TLS terminates at Nginx, a load balancer or another reverse proxy, configure
the immediate proxy IP addresses in `DENTAL_TRUSTED_PROXY_IPS` as a
comma-separated list of literal IPs. The proxy must overwrite/forward
`X-Forwarded-Proto: https`; the API processes forwarded headers only from
those explicitly trusted IPs and limits the forwarded chain to one hop.
Do not set unrestricted forwarded-header mode or clear the trusted-proxy
lists: accepting spoofed `X-Forwarded-Proto` from arbitrary clients would
allow an attacker to make an HTTP request appear secure to these endpoints.
Keep the API listener private so only the configured proxy can reach it.
For direct TLS termination at Kestrel, leave `DENTAL_TRUSTED_PROXY_IPS` empty.

## PowerSync migration order and RLS-safe legacy backfill

The clinical sync migration is a dependent migration, not a standalone table
bootstrap. Apply the reviewed core tenant RLS, platform RLS, trusted-device
security and append-only receipt migrations first (the security stack currently
tracked by PR #59 → PR #43 → PR #31). The migration fails closed unless
`TrustedDevices`, `SyncOperationReceipts`, `Visits`, `Patients` and
`Staff` already exist with ENABLE and FORCE ROW LEVEL SECURITY, and the
signed tenant-context helper and the two device/receipt tenant policies exist.
It does not create fallback device or receipt tables without RLS.

The migration locks the receipt and visit tables, adds the operation UUID
columns, and backfills legacy rows deterministically from their immutable row
IDs (`OperationId = Id`). Because FORCE RLS also applies to the migration
owner, it uses a no-argument, one-transaction SECURITY DEFINER helper owned by
the restricted NOLOGIN `dental_auth_definer` role. That helper receives only
temporary column-level SELECT/UPDATE privileges, is executed and dropped
inside the same transaction, and the schema/column privileges are revoked
before COMMIT. RLS is never disabled, the mobile/runtime role receives no
extra privilege, and a retry produces the same legacy identifiers.

The migration then validates non-empty operation UUID constraints, unique
clinic-scoped idempotency indexes, and composite same-clinic foreign keys from
visits to patients and dentists. This is source-reviewed draft SQL only:
clean-database and populated-database PostgreSQL execution, rollback and
re-application evidence are still required before production approval.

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
normal API access token plus a per-request HMAC-SHA256 proof from the enrolled
device secret. The proof binds clinic, user, device, client database ID,
timestamp, nonce and the canonical hash of the complete operation batch. The
API rejects stale proofs, payload tampering and unknown device keys before
opening the mutation transaction. The first authenticated upload endpoint is
limited to patient create/update and append-only visit creation. PostgreSQL
stores clinic-scoped receipts keyed by a stable operation UUID; device and client cursor IDs remain audit metadata.
The UUID is created once and persisted in an encrypted local-only metadata table
against the PowerSync queue cursor; client ID and sequence ID remain diagnostic
fields, not the sole idempotency key. Retrying a committed upload cannot apply it
twice. Patient updates use the previous version recorded by PowerSync and return
the current server row on a stale-version conflict. The Flutter connector saves
every rejected operation and its server response in the encrypted local-only
sync_conflicts table before completing that CRUD transaction. A read-only
conflict review screen exposes the local payload and server response; it does
not auto-merge clinical notes. Appointments, billing, alerts, odontogram,
treatment-plan and laboratory mutations remain read-only from the offline
upload protocol until their own domain validation and conflict policies are
implemented.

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
database key, authenticates each chunk with clinic-bound associated data,
rejects tampering and wrong-clinic restores, and writes through temporary files.
Synthetic tests cover multi-chunk backup, new-device recovery and tampering.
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
- The API issues a device-specific HMAC-SHA256 offline lease using the scoped
  clinic/user/role proof secret, with a 12-hour maximum lifetime,
  clinic/user/device/role claims and a narrow offline write scope. Owners and
  dentists may create/update patients and append visits offline; reception may
  create/update patients only; assistants and accountants are read-only.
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

A ClinicalSyncSession coordinator now provides startOnline/startOffline,
registers the device and renews its lease on the online path, verifies the
stored lease before opening the encrypted database on both paths, connects the
PowerSync connector, pauses replication in the background and resumes it in the
foreground. A five-minute monitor renews online leases when they approach the
six-hour renewal window and locks the workspace when an offline lease expires.
The first-sync completion marker is stored in a local-only sync_metadata table:
offline startup and all offline reads/writes are blocked until PowerSync has
completed its first sync. The main Flutter login/restore/logout flow calls
this coordinator when POWER_SYNC_ENDPOINT is supplied at build time. On
restart without a network, the non-secret saved user/clinic/role metadata and
device-bound lease reopen only that identity's previously synchronized cache.
The current UI falls back to cached patients, visits, appointments and
invoices; patient creation/editing and owner/dentist append-only visit creation are the only offline writes exposed.
Device rejection, staff revocation and clinic suspension clear authorization
and trigger the app's session-lock/logout path.

Hardware-backed key protection where available, key rotation,
safe migration, secure deletion and production encrypted backups remain
required before actual patient data is stored locally.

## Release gates

- [ ] Obtain a successful CI run for the 12-stream PostgreSQL/two-clinic/five-role test and patient/visit upload smoke tests.
- [ ] Validate the example YAML with the pinned PowerSync Service runtime.
- [x] Add the Flutter synced schema, encrypted SQLite opening, local conflict table and first-sync readiness marker (synthetic tests only).
- [x] Add OS secure-storage key generation and AES-256-GCM recovery-bundle foundation (synthetic tests only).
- [x] Add patient create/update and append-only visit uploads with stable UUID receipts, optimistic patient version checks and durable conflict preservation.
- [x] Add ClinicalSyncSession coordinator for online/offline start, lease gating, connector setup, lease renewal/expiry monitor, first-sync readiness and logout cleanup.
- [x] Wire ClinicalSyncSession into Flutter login/restore/logout and foreground/background lifecycle; offline use is blocked until the first PowerSync sync completes.
- [ ] Extend API upload support to appointments, billing, alerts, odontogram, treatment plans and laboratory cases with domain-specific conflict rules.
- [x] Add trusted-device registration, encrypted device-secret storage, 12-hour HMAC offline leases, one-time proof timestamps and owner revocation API.
- [x] Add local lease verification and require an authorization callback before opening the encrypted clinical database.
- [x] Connect device registration, online lease renewal, local logout lease clearing and authorization-failure disconnect to the Flutter app lifecycle.
- [ ] Add immediate remote-revocation notification; an already-issued offline lease remains usable only until its bounded 12-hour expiry while the device is disconnected.
- [ ] Add recovery-code UX, key rotation and secure database migration/deletion.
- [ ] Test interrupted sync, partial upload, duplicate delivery and two-device edits.
- [ ] Validate encrypted release builds on Android, iOS and Windows.
- [x] Add chunked AES-256-GCM encrypted backup/restore helper and synthetic multi-chunk/tamper tests.
- [ ] Connect backup helper to UI/scheduling and run production Android/iOS/Windows restore and key-recovery drills.
- [ ] Complete independent security, clinical and Mauritanian data-protection review.

No production clinical data or production deployment is permitted until all
release gates are closed.
