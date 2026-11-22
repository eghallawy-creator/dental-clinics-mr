# PowerSync Service — isolated synthetic proof-of-concept

**DO NOT USE REAL PATIENT DATA.** Reviewed the supplied
`powersync-service(3).zip`: source package `@powersync/service-image`
v1.29.1, Apache-2.0, same upstream version as our existing service sandbox.
Use the pinned upstream image, not a wholesale copy of the monorepo.

This lab is NOT connected to the clinical API, the main PostgreSQL database,
or the Flutter `Table.localOnly` encrypted test database. It only exercises
local container configuration and a narrowly scoped fake-data sync stream.

## Implemented lab boundaries

- A dedicated `powersync_fake` PostgreSQL instance with the fixed table
  `fake_events`. Two synthetic identities have one record each:
  `fake-clinic-a` and `fake-clinic-b`.
- A single edition-3 Sync Stream, with exact condition:
  `WHERE owner_id = auth.user_id()`. The user ID is taken from a signed
  short-lived FAKE JWT `sub`, **not** from a client-supplied URL parameter.
- MongoDB single-node replica set is bootstrapped by `mongo-rs-init` to
  support PowerSync storage.
- Opt-in Docker Compose profile, internal network, and loopback-only
  `127.0.0.1:8088:80` port binding; PowerSync itself listens on port 80.
- Disposable independent HS256 lab secret, no clinical JWT signing key.
  Telemetry sharing is disabled in this lab.
- Static CI rejects broadened sync SQL and validates Compose syntax. A separate runtime CI job starts the isolated PostgreSQL 17, MongoDB replica set and PowerSync 1.29.1 containers, checks `/probes/liveness`, and validates both five-minute synthetic JWT fixtures. This is a service-startup check, not proof of an authenticated client sync stream or two-device convergence.

**This is only synthetic test authorization.** A real app needs a separately
verified JWKS/issuer/audience model, enrolled devices, approved clinic claims,
PostgreSQL RLS review, staff permissions and revocation. The HMAC signing
secret must never be embedded in an app.

## Local trial

1. Copy `infra/powersync-lab/.env.example` to `infra/powersync-lab/.env`.
   Replace placeholders with two distinct cryptographically random secrets
   (32+ characters), including the password within `PS_LAB_PG_URI`.
2. From the repository root, run:

   ```sh
   python3 scripts/check_powersync_lab.py
   python3 -m unittest discover -s scripts -p 'test_powersync_lab_auth.py' -v
   set -a
   . infra/powersync-lab/.env
   set +a
   export POWERSYNC_CONFIG_B64="$(base64 -w0 infra/powersync-lab/powersync.yaml)"
   docker compose --env-file infra/powersync-lab/.env \
     -f infra/powersync-lab/compose.yaml \
     --profile powersync-lab up -d
   ```

3. Use the local-only signer to issue a **five-minute test token** for each
   fake subject (this does not connect the Flutter app):

   ```sh
   python3 scripts/generate_powersync_lab_token.py fake-clinic-a
   python3 scripts/generate_powersync_lab_token.py fake-clinic-b
   ```

4. Check service/container logs and a real authenticated sync stream before
   asserting the replica is working. CI now verifies service liveness and token
   fixture scope only; it **does not establish** working device-to-device
   synchronization or prove that the two synthetic records are delivered only
   to their intended clients.
5. Stop the containers with:

   ```sh
   docker compose --env-file infra/powersync-lab/.env \
     -f infra/powersync-lab/compose.yaml \
     --profile powersync-lab down
   ```

If upgrading from an older FAKE database initialized before the `owner_id`
column was added, rebuild **only the disposable lab volumes** (using
`down --volumes`) after confirming they contain no useful data. Never run this
against any clinical PostgreSQL data.

## What is NOT complete

- Remote PowerSync connector in Flutter, validated token issuance by .NET,
  authorized upload/retries, conflict policy and signed device enrollment.
- End-to-end patient record encryption or secure attachment sync.
- Two native devices tested against a live sync service, network interruption
  and replay tests, rogue-clinic isolation / penetration tests.
- Offline across devices without Internet needs a functioning local LAN
  reachable host; local storage alone cannot transfer changes to another
  disconnected device.

Review/pin an immutable image digest before production-style testing.
All changes are held for review on a separate PR. Do not merge to `main`
without the repository owner's explicit approval.
