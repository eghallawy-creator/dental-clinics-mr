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

8. Keep the Service on a private network behind TLS. Do not expose its admin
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
- parameters: a JSON object containing clinic_id and role.

The JSON parameters object is important: PowerSync Sync Streams'
auth.parameter('clinic_id') and auth.parameter('role') read this signed
object. They do not read arbitrary top-level custom claims. The JWK in
powersync.yaml must use the same key ID, HS256 algorithm and Base64URL key.

The current ordinary API token is not reused as the PowerSync token. This
prevents an API audience or expiry policy from being silently assumed to fit
the replication service. Deactivation and clinic suspension prevent new sync
tokens from being issued. Do not assume that an already-open Service connection
is instantly revoked; implement and test disconnect/re-authentication plus the
separate bounded offline lease before production.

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
model conventions. They must be checked against a real PostgreSQL schema
created by reviewed migrations before enabling replication. The current
repository still lacks a production migration baseline.

## What this does NOT complete

PowerSync Service is the replication/download component; it does not replace
the ASP.NET Core domain API. Client writes must be uploaded through the API,
where clinic authorization, role policy, idempotency, audit and validation are
enforced. Never grant the mobile app direct write credentials to PostgreSQL.

Still required before clinical use:

1. PostgreSQL integration tests proving every stream excludes the other clinic
   and every role sees only its authorized tables/columns.
2. Flutter synced schema matching the exact stream table and column names.
3. Production encrypted database opening with a device-bound key provider;
   the existing encrypted test lab still uses fake data only.
4. Signed offline authorization leases with bounded expiry, device binding,
   recovery, rotation and revocation behavior.
5. Durable upload queue through ASP.NET endpoints, with operation IDs,
   transactional semantics, replay safety and explicit conflict handling.
6. Tests for token expiry, disabled staff, suspended clinics, revoked devices,
   reconnect, partial upload failure, duplicate delivery and two-device edits.
7. Encrypted backup/restore drills and independent medical-data security review.

No real patient data, clinical deployment, or merge to main is approved by
this configuration example.
