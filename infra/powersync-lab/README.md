# PowerSync Service — synthetic end-to-end isolation lab

**FAKE DATA ONLY. Never connect this lab to the clinical database or use patient data.**

Reviewed the supplied `powersync-service(3).zip`: PowerSync Service v1.29.1,
Apache-2.0. The lab uses the upstream image pinned to that release; it does not
vendor the service monorepo.

## What the lab is designed to verify

- A dedicated PostgreSQL database `powersync_fake` contains only
  `fake_patients` with a `clinic_id` UUID and synthetic demographic fields.
- The only Sync Stream query requires the signed `scope=sync` and clinic claims,
  plus an explicit role allowlist (`owner`, `dentist`, `assistant`, `reception`). Accountants
  are intentionally excluded from this clinical-demographics stream.
- The PowerSync service validates short-lived RS256 tokens using the API's
  public JWKS. A small nginx sidecar serves a temporary copy of the public key;
  no private signing key enters the PowerSync container.
- MongoDB runs as a single-node replica set for PowerSync storage.
- The network is internal, the PowerSync host port is loopback-only
  `127.0.0.1:8088`, the service has a liveness healthcheck, and the stack is
  opt-in under the `powersync-lab` Compose profile.
- Flutter E2E tests use `ConnectRequest.downloadOnly` and an encrypted
  `sqlite3mc` database. The test asserts that owners, a dentist and an assistant in clinic A
  receive clinic A's synthetic patient summary, clinic B receives only its own,
  and an accountant in clinic A receives no rows. Each client can still read
  its permitted cache after disconnect.

The API database and PowerSync source database are separate. The E2E helper
copies only the API's public JWKS and inserts synthetic rows using the clinic
GUIDs and role identities returned by the authenticated API. It does not copy any
clinical records.

## Local E2E run

Prerequisites: Docker Compose, Flutter/Dart compatible with the app's
`>=3.10.0` constraint, and a running local Development API.

1. Start the Dental API on `http://127.0.0.1:5000`, bootstrap the two
   synthetic clinics `clinic-a@example.invalid` and
   `clinic-b@example.invalid`, and configure:
   - `DENTAL_SYNC_RSA_PRIVATE_KEY_PATH`: mounted/generated RSA PKCS#8 key
     (2048 bits or larger)
   - `DENTAL_SYNC_KEY_ID`: key identifier
   - `DENTAL_SYNC_ISSUER=dental-mr-sync`
   - `DENTAL_SYNC_AUDIENCE=dental-powersync`
   - `DENTAL_POWERSYNC_ENDPOINT=http://127.0.0.1:8088`
   - `ASPNETCORE_ENVIRONMENT=Development`
2. Set `DENTAL_TEST_BASE=http://127.0.0.1:5000` and
   `DENTAL_BOOTSTRAP_PASSWORD` to the synthetic clinic bootstrap password.
3. From the repository root, run:

   ```sh
   python3 scripts/prepare_powersync_e2e.py start
   cd apps/clinic_app
   flutter pub get
   flutter test --dart-define=POWERSYNC_E2E=true test/powersync_synthetic_e2e_test.dart
   cd ../..
   python3 scripts/prepare_powersync_e2e.py stop
   ```

The helper creates a random disposable lab password, fetches the public JWKS,
starts the fake-only Compose stack, inserts two synthetic patient summaries,
and waits for the PowerSync liveness probe.
The stop command removes only this lab's containers and volumes and deletes
its generated `.env` and `jwks.json`.

## Security boundaries and remaining work

- This is a **synthetic read-only** PowerSync E2E test target, not full clinical
  synchronization. CI is configured to start the API and isolated service, then
  run the encrypted Flutter E2E test. GitHub currently marks jobs failed before
  any step starts, so this test has not yet completed on a hosted runner. The
  real clinic UI is not yet connected to PowerSync.
- No production patient table, attachment, medical image or PHI is replicated.
- No upload/mutation handler, offline write queue, conflict resolution or
  clinical Sync Stream exists yet.
- The five-minute API token does not remotely erase an offline cache or prove
  that an already-open WebSocket is closed on expiry.
- Device UUIDs are enrolled per staff account but are not yet hardware-backed
  proof-of-possession keys.
- Production needs a reviewed clinic/role-specific read model, PostgreSQL RLS,
  key rotation, encrypted backup/recovery, attachment encryption, offline
  authorization policy and independent penetration/privacy/legal review.
- Offline synchronization between devices requires a reachable LAN or service
  endpoint. A device with no Internet and no LAN cannot transfer changes to
  another device.

Do not deploy this lab publicly or merge the stacked PRs without the owner's
explicit review and approval.
