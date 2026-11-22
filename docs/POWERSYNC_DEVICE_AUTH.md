# PowerSync device authorization and synthetic read-only E2E

**Status: device authorization foundation plus a synthetic read-only PowerSync E2E lab. No clinical PowerSync stream is enabled.**

This layer prepares a credential boundary between the existing dental API and
a self-hosted PowerSync service. The isolated E2E lab downloads only synthetic
patient-summary rows to an encrypted test database. It does not sync clinical
data and does not authorize any real patient record to be replicated.

## Implemented API contract

All device-management and token endpoints require an existing authenticated
staff access token. The existing API middleware rechecks that the staff account
and clinic are active on every request.

| Method | Path | Access | Purpose |
| --- | --- | --- | --- |
| GET | `/api/v1/sync/jwks` | Public; exposes public key only | PowerSync verifies RS256 tokens |
| GET | `/api/v1/sync/devices` | Staff; owner sees clinic devices, other staff see their own | List enrolled devices |
| GET | `/api/v1/sync/devices/{deviceId}` | Same clinic; owner or device owner | Read device metadata |
| POST | `/api/v1/sync/devices` | Staff | Register or idempotently re-confirm this staff member's device |
| DELETE | `/api/v1/sync/devices/{deviceId}` | Staff; owner can revoke clinic devices | Revoke one enrolled device |
| POST | `/api/v1/sync/token` | Staff + active enrolled device | Issue a five-minute PowerSync token |

Token claims include:
- `sub`: authenticated staff user GUID
- `clinic_id`: clinic GUID derived from the API's signed session, never from the request body
- `device_id`: enrolled device GUID
- `role`: current staff role
- `scope=sync`, `iss`, `aud`, `iat`, `exp`, and unique `jti`

The device record is scoped through Finbuckle's clinic tenant filter. A device
cannot obtain a token for another staff member or clinic. A clinic owner can
revoke any device in their clinic; other staff can revoke only their own device.
Revoked devices cannot obtain a new token. The existing online middleware also
rejects suspended clinics and disabled staff.


## Flutter client foundation

`apps/clinic_app/lib/powersync_device_auth.dart` now provides a custom
PowerSync `Authenticator` for the existing SDK dependency `powersync: ^2.6.2`:

- Keeps a random device UUID in OS secure storage, separately for each staff account.
- Registers the device once per authenticator session, then fetches short-lived tokens.
- Caches credentials in memory, refreshes after SDK invalidation, and rejects expired
  tokens or non-HTTPS service URLs (localhost HTTP is allowed only for development).
- Exposes `connectReadOnly()`, which uses SDK 2.6+'s
  `ConnectRequest.downloadOnly`; there is intentionally no mutation uploader.
- Exposes `revokeCurrentDevice()`; call it after disconnecting and clearing the
  encrypted local database. If the network call fails, the local device ID remains
  so the server revocation can be retried.

The authenticator is integrated into a clinic-app device-management screen:
staff can register this device, obtain a short-lived token without displaying
it, list permitted devices and revoke their own device (owners can revoke
clinic devices). The screen does not connect a clinical database or start
clinical synchronization. Unit tests use a fake API and synthetic tokens. A
separate opt-in E2E test uses the real local Development API, the pinned
PowerSync Service container, a public-only JWKS sidecar and an encrypted
Flutter SQLite database. It verifies
two clinics, owner/dentist/assistant/accountant role outcomes, offline reads
after disconnect, database reopen with the same test key and plaintext marker
scans. The API smoke test separately verifies receptionist enrollment/token
issuance before deactivation and rejects token renewal after deactivation.
These tests use only synthetic rows and do not establish production readiness.

## Key configuration

Mount an RSA PKCS#8 PEM private key as a secret file; do not commit it, put it
in app assets, or return it from an API. Use an RSA key of at least 2048 bits.

Required configuration:
- `DENTAL_SYNC_RSA_PRIVATE_KEY_PATH`: mounted private-key file path
- `DENTAL_SYNC_KEY_ID`: stable key identifier, 1–64 safe characters
- `DENTAL_SYNC_ISSUER`: token issuer (default `dental-mr-sync`)
- `DENTAL_SYNC_AUDIENCE`: audience (default `dental-powersync`)
- `DENTAL_POWERSYNC_ENDPOINT`: service URL; HTTPS is mandatory outside Development localhost

When no private-key path is configured, the token and JWKS endpoints return
503 and the rest of the API can run normally. If a path is configured but the
key or endpoint is invalid, application startup fails closed.

PowerSync's client-auth configuration will use the public JWKS endpoint and
the matching audience, for example:

```yaml
client_auth:
  jwks_uri: https://api.example.invalid/api/v1/sync/jwks
  audience: ["dental-powersync"]
```

This is a configuration fragment only; it is not a deployable service config.
The PowerSync container must be able to reach the JWKS URL over trusted HTTPS.

## Database change

`infra/migrations/20261122_powersync_device_registry.sql` creates the additive
`SyncDevices` table. The Development bootstrap creates the same table for
synthetic tests. The project still has no production EF migration baseline:
review this SQL against the live schema, verify a backup, rehearse restore and
rollback, and apply it only through an approved migration process.

## Important security limitations

1. The device UUID is a server-enrolled identifier, not cryptographic proof of
   possession or hardware attestation. A future version should bind enrollment
   to a device-held asymmetric key and challenge-response proof.
2. Only one active signing key is exposed by the current JWKS implementation.
   Planned key rotation requires an overlapping multi-key JWKS deployment and
   a cache/expiry runbook before changing the active signer.
3. A five-minute token limits new credential issuance after revocation; it
   cannot remotely erase data already downloaded to a disconnected device.
   Do not assume expiry forcibly closes an already-established sync connection:
   connection termination behavior must be verified against the deployed service.
   Offline authorization duration, app lock, local key retention, secure logout,
   and remote wipe-on-reconnect still need explicit design and testing.
4. The only connected stream is the synthetic `fake_patients` lab table.
   No production clinical table is replicated. Future clinical projections
   must filter by the signed `clinic_id`, `scope`, and approved role claims.
   These filters are not a substitute for PostgreSQL RLS or API authorization.
5. No mutation upload handler is implemented. Do not enable writable local
   clinical tables until a server-side allowlist, role checks, validation,
   idempotency, optimistic concurrency, audit events and conflict policy exist.
6. The clinic UI now registers/revokes devices and requests credentials, but
   it deliberately does not connect the production clinical database. The
   actual PowerSync connection is exercised only by the isolated synthetic
   E2E harness.
7. No real patient data, image attachments, or clinical records may be used
   for this prototype. Independent penetration, privacy, medical and legal
   review is required before any production deployment.

## Next integration gates

- Add an approved logout/session-expiry sequence that disconnects any future
  sync database, clears its local cache and handles device-key revocation/recovery.
- Build a dedicated read-only clinical projection database and reviewed per-clinic,
  per-role Sync Streams; never point replication at the OLTP database.
- Extend live tests to physical Android/iOS devices, multiple devices per clinic,
  network interruption, token expiry, device revocation during an open connection,
  clinic suspension and malicious tenant claims.
- Design an upload protocol separately: server-side command allowlist, idempotency,
  optimistic concurrency, audit and conflict resolution; keep download-only meanwhile.
- Complete key rotation, secure backup/restore and key-loss recovery tests on
  Windows, Android and iOS release builds.
