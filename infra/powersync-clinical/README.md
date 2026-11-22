# Clinical PowerSync service — opt-in configuration only

This directory contains a configuration example, not an enabled clinical sync
deployment. It is intentionally excluded from the main Docker Compose stack.
Do not point it at production or real patient records until every gate below
has passed.

## Source and version

- Flutter/Dart SDK source archive reviewed: PowerSync 2.6.2.
- PowerSync Service source archive reviewed: 1.29.1, Apache-2.0.
- The Service archive uploaded again as powersync-service(6).zip is byte-for-byte
  identical to the earlier uploaded archives; it is not a newer release.
- Keep the Service as a pinned upstream runtime image rather than copying its
  entire source tree into this application. The current synthetic sandbox uses
  journeyapps/powersync-service:1.29.1; pin an immutable image digest before
  any controlled deployment.

## Configuration

1. Create a dedicated PostgreSQL logical-replication account for the clinic
   database. Grant only the permissions required for logical replication and
   reading the published tables.
2. Create a separate PostgreSQL database for PowerSync bucket storage and a
   dedicated storage account. The Service creates its own powersync schema.
   PostgreSQL 14+ permits source and bucket storage on the same server, but
   separate databases and credentials remain preferable.
3. Configure PostgreSQL logical replication (wal_level=logical, replication
   slots and WAL senders) and verify the required publication/table privileges.
4. Copy powersync.yaml.example to powersync.yaml and
   sync-config.yaml.example to sync-config.yaml.
5. Set PS_DENTAL_SOURCE_URI and PS_DENTAL_STORAGE_URI to TLS-verified
   connection URIs. Never use the synthetic lab database for clinical records.
6. Set DENTAL_POWERSYNC_JWT_SECRET in the API secret store to a unique,
   random value of at least 32 UTF-8 bytes. Do not reuse DENTAL_JWT_SECRET.
7. Set PS_DENTAL_POWERSYNC_JWK_K to Base64URL(UTF-8(secret)) for the Service
   JWK. With the secret already exported in the protected shell, generate it
   using this command:

   python3 -c 'import os,base64; print(base64.urlsafe_b64encode(os.environ["DENTAL_POWERSYNC_JWT_SECRET"].encode()).decode().rstrip("="))'

8. Set DENTAL_DEVICE_SECRET_ENCRYPTION_KEY to Base64URL(32 random bytes).
   It protects per-device HMAC proof keys at rest and must differ from the API,
   PowerSync and database keys.
9. Keep the Service on a private network behind TLS. Do not expose its admin
   endpoints or database ports publicly.

## Authentication contract

The API endpoint POST /api/v1/sync/token issues a separate five-minute
read-only JWT after the normal API authentication middleware has revalidated
the active staff account and clinic.

The token has:

- sub: authenticated staff ID.
- clinic_id: signed clinic ID.
- aud: dental-powersync.
- iat and exp: explicit issue and expiry times (five-minute lifetime).
- kid: dental-powersync-v1.
- scope: clinic_sync:read.
- parameters: a JSON object containing clinic_id and role; device-bound
  tokens also contain device_id and are issued only for an active registered
  device.

The JSON parameters object is important: PowerSync Sync Streams'
auth.parameter('clinic_id') and auth.parameter('role') read this signed
object. They do not read arbitrary top-level custom claims. The JWK in
powersync.yaml must use the same key ID, HS256 algorithm and Base64URL key.

The current ordinary API token is not reused as the PowerSync token. This
prevents an API audience or expiry policy from being silently assumed to fit
the replication service. Device-bound sync tokens are issued only to active
registered devices. Staff deactivation, clinic suspension and device revocation
prevent new tokens/leases from being issued. An already-issued offline lease
remains valid until expiry (maximum 12 hours) while the device is disconnected;
the Flutter lifecycle must enforce that bound and disconnect/re-authenticate
when online access is denied. The device proof secret is separate from the
SQLite key and is stored in OS secure storage. The server stores only its
AES-256-GCM encrypted form; the client proves possession with a one-time
timestamped HMAC request.

## Data boundaries in the example

- Every stream filters rows by the signed clinic_id parameter.
- Each stream additionally filters by the role allowed by the corresponding
  existing API policy.
- The dentist-resource and chair streams select only IDs, names and active
  status; the client can filter inactive resources for new bookings while still
  resolving historical appointments. The billing patient stream selects only
  patient IDs and names. PasswordHash and email addresses are never replicated.
- Platform administrator tables, clinic directory metadata, audit tables and
  synthetic image bytes are not included.
- Patient image/DICOM data must use the separately reviewed encrypted object
  storage workflow; do not add binary images to these streams by default.

The query names and PascalCase source identifiers reflect the current EF Core
model conventions. Every source table has an explicit lowercase alias matching
the Flutter SQLite schema (for example, `FROM "Patients" AS patients`). The
accountant-only patient-name stream deliberately shares the `patients` alias.
The queries must be checked against a real PostgreSQL schema
created by reviewed migrations before enabling replication. The current
repository still lacks a production migration baseline.

## What this does NOT complete

PowerSync Service is the replication/download component; it does not replace
the ASP.NET Core domain API. The Flutter connector uses the normal API token
for uploads; the first transactional upload lane supports patient create/update
only. Tenant-scoped receipts make retries idempotent, stale patient versions
return the server snapshot, and rejected local operations are preserved in the
encrypted local-only conflict table. Other clinical tables remain download-only
until their domain-specific write rules are implemented. Never grant the mobile
app direct write credentials to PostgreSQL.

Still required before clinical use:

1. Obtain a successful CI run for the PostgreSQL stream test. It executes all
   twelve example SQL queries against the actual CI PostgreSQL schema for two
   clinics and five roles, using a test-only auth.parameter() shim. The actual
   PowerSync Service config still needs a Service-side validation run.
2. Build the Flutter app with
   --dart-define=POWER_SYNC_ENDPOINT=https://your-private-powersync-host and
   validate login, offline restart, expiry, logout and device-revocation flows
   on Android, iOS and Windows. Automated tests currently use synthetic data.
3. Expand API-backed upload transactions to appointments, visits, billing,
   alerts, odontogram, treatment plans and laboratory cases, each with
   domain-specific idempotency and conflict rules.
4. Connect the implemented device registration, HMAC offline lease, local
   lease verifier and owner revocation APIs to the Flutter login/logout and
   reconnect lifecycle. Existing offline leases expire within 12 hours; remote
   revocation cannot instantly invalidate a disconnected device.
5. Connect the chunked AES-GCM encrypted backup/restore helper to the
   backup UI and run production key-rotation drills. The helper is implemented
   and covered with synthetic tests, but is not yet scheduled or surfaced in UI.
6. Add recovery-code presentation/rotation UX and run backup/restore drills on
   Android, iOS and Windows, including interrupted backup, wrong recovery code,
   lost device and key recovery.
7. Complete two-device outage/reconnect tests and independent clinical/security
   review before any real patient data is used.

No real patient data, clinical deployment, or merge to main is approved by
this configuration example.
