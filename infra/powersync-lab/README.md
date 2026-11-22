# PowerSync Service — device-bound synthetic runtime E2E lab

This is an opt-in integration lab for the reviewed PowerSync Service image
`journeyapps/powersync-service:1.29.1`. It is separate from the production
clinical API database and contains only two synthetic patient-summary rows.
It must never be pointed at `dental_demo`, a production PostgreSQL instance,
or real patient data.

## Security boundary

- The only replication source is the separate `powersync_fake` PostgreSQL
  database and the `public.fake_patients` table. Every fixture name begins
  with `FAKE-`.
- The only sync stream requires signed `clinic_id`, `role`,
  `device_id`, and `scope=clinic_sync:read` parameters. The clinic UUID is
  explicitly cast before comparison.
- PowerSync validates the Dental API's RS256 tokens using the API's public
  JWKS. The lab receives public JWK material only; the private RSA signing key
  remains in the API process.
- Each E2E client registers an active device using its own HMAC proof secret.
  The API encrypts that secret at rest. The service never receives the device
  proof secret.
- The test verifies owner, dentist, assistant, reception, accountant and a
  second-clinic owner. Accountant receives no rows from this clinical stream.
- Device revocation is checked by attempting to obtain a new PowerSync token
  after the owner revokes the device.
- Local PowerSync SQLite is encrypted with a key from the device-key-vault
  abstraction. The test checks for plaintext fixture markers, closes the DB,
  reopens it with the same key, and confirms offline rows remain readable.
- Docker uses an internal network; only the service's synthetic port is
  published to `127.0.0.1:8088`. PostgreSQL, MongoDB and the JWKS sidecar are
  not published to the host.
- No clinical table, appointment, invoice, payment, image, file or live patient
  record is part of this lab.

## Prerequisites

1. Docker Engine and Docker Compose v2.
2. A separate Dental API instance running in **Development** on loopback,
   connected only to the disposable synthetic `dental_demo` database.
3. The API must have:
   - `DENTAL_SYNC_RSA_PRIVATE_KEY_PATH` and `DENTAL_SYNC_KEY_ID` configured
     with a private RSA key (at least 2048 bits);
   - `DENTAL_POWERSYNC_ENDPOINT=http://127.0.0.1:8088`;
   - `DENTAL_DEVICE_SECRET_ENCRYPTION_KEY` configured with a dedicated
     32-byte key encoded as Base64;
   - synthetic demo accounts created by `--bootstrap-demo`.
4. Set `DENTAL_BOOTSTRAP_PASSWORD` to the synthetic bootstrap password.
   Never use a production password or real account.

The setup helper rejects non-loopback API and PowerSync endpoints, validates
that the JWKS contains public RS256 keys only, creates a random lab PostgreSQL
password, and writes temporary `.env` and `jwks.json` files with restrictive
permissions.

## Run the local runtime E2E

From the repository root:

```sh
python3 scripts/prepare_powersync_e2e.py start
```

Then from `apps/clinic_app`:

```sh
flutter test --dart-define=POWERSYNC_RUNTIME_E2E=true \
  test/powersync_clinical_runtime_e2e_test.dart
```

The test logs in to synthetic clinic accounts, registers a per-user device,
connects the Flutter PowerSync SDK to the pinned service, checks clinic and
role filtering, verifies encrypted offline reopen, and confirms that owner
revocation prevents subsequent credential issuance.

Inspect logs when needed:

```sh
python3 scripts/prepare_powersync_e2e.py logs
```

Stop and remove only the synthetic lab volumes:

```sh
python3 scripts/prepare_powersync_e2e.py stop
```

Do not manually delete `.env` or `jwks.json` if Docker cleanup fails; keep
them and retry the explicit stop command.

## CI and release status

`scripts/check_powersync_lab.py` and
`scripts/test_powersync_lab_auth.py` statically reject unscoped or broadened
stream queries. The workflow validates Compose syntax with placeholder
credentials; it does not run the full API + PowerSync + Flutter runtime E2E.

The full local E2E has **not yet been executed in this environment** because
GitHub Actions jobs are failing before runner assignment. Do not claim runtime
acceptance until the local test completes with inspectable logs and the same
test is wired to a working CI runner.

The image tag is pinned to version 1.29.1, but an immutable image digest must
still be resolved and pinned before production use. This lab does not authorize
real clinical data, and it does not replace PostgreSQL RLS proofs, offline
security review, migration testing, key rotation or disaster-recovery drills.
