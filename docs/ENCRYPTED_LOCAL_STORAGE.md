# Encrypted local SQLite — synthetic-only integration

**Status: engineering test. NO REAL PATIENT DATA. NO REMOTE CLINICAL SYNC.**

The Flutter project uses PowerSync Dart SDK 2.6.2 and the `sqlite3mc` native
engine via `hooks.user_defines.sqlite3.source=sqlite3mc` in pubspec.yaml.

## Current implemented components

- `apps/clinic_app/lib/encrypted_synthetic_lab.dart`: PowerSync SQLite
  `EncryptionOptions`, local-only `encrypted_fake_records` table.
- `apps/clinic_app/lib/synthetic_device_key_vault.dart`: 256-bit random
  synthetic encryption key, persisted only using `flutter_secure_storage`
  and returned exclusively to a local in-memory encryption callback.
- `apps/clinic_app/lib/device_encrypted_synthetic_lab.dart`: binds the
  encrypted SQLite prototype to the OS secret provider. An existing DB without
  its key fails closed; no plaintext fallback or silent rekey.
- `apps/clinic_app/test/encrypted_synthetic_lab_test.dart`: encrypted DB
  reopen, missing plaintext marker and incorrect-key rejection.
- `apps/clinic_app/test/device_encrypted_synthetic_lab_test.dart`: persisted
  fake records with OS-vault-backed key, missing-key and wrong-key failures.
  The test substitutes an in-memory secret provider; native release verification
  is **not** yet complete.

The encryption wrapper and OS-backed key path are deliberately opt-in test
modules; the real patient UI remains **online-only** and must not use this
prototype for patient files. The key is currently device-wide and synthetic
only, not separated per clinic, account or device enrollment. This is not
production key management, key rotation, or recovery.

## Security boundaries and remaining work

1. Build and verify native encrypted release artifacts on actual Windows,
   Android and iOS devices, including keychain loss/reinstall.
2. Define independent clinic/user/device-specific keys, safe rotation and
   recovery, encryption of attachments, cache sanitization, and encrypted backups.
3. Server-issued scoped sync tokens, per-clinic validation and RLS, expiry and
   device/session revocation. Offline revocation has an unavoidable latency
   until a device reconnects; define a bounded offline authorization policy.
4. A persistent per-operation upload queue, idempotent .NET writes, conflict
   detection, two-device reconciliation and refusal of unauthorized uploads.
5. Recovery of an authorized user without leaking decryption keys, plus deletion
   and secure cache migration from any older unencrypted stores.
6. Independent clinical, privacy/legal, and penetration reviews.

The separate `infra/powersync-lab` service is still a FAKE-data PostgreSQL +
MongoDB exercise. Its scoped fake stream **is not connected** to the encrypted
Flutter test table. No end-to-end encrypted PHI synchronization has been
implemented or approved.

Upstream: https://pub.dev/documentation/powersync/latest/powersync/EncryptionOptions-class.html
