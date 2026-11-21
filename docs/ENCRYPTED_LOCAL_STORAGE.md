# PowerSync encrypted local SQLite: test-only integration

Actual PowerSync 2.6.2 SDK encryption is enabled through the sqlite3mc native engine. The Flutter integration uses EncryptionOptions(key: key) with a caller-provided test key and a local-only table restricted to generated FAKE records.

- apps/clinic_app/lib/encrypted_synthetic_lab.dart: functional encrypted SQLite wrapper.
- apps/clinic_app/test/encrypted_synthetic_lab_test.dart: temporary encrypted file write, plaintext file check, wrong-key refusal and correct-key reopen.
- hooks.user_defines.sqlite3.source=sqlite3mc in apps/clinic_app/pubspec.yaml.

This is a test laboratory only, with no real patient data and no connection to a PowerSync synchronization server. It is not a production clinical cache.

Required before use with actual clinics:
1. Validate encrypted native release builds on Windows, Android and iOS.
2. Device-bound OS key storage (Windows DPAPI, Android Keystore, iOS Keychain), key rotation and recovery.
3. Authenticated tenant-isolated PowerSync sync rules, server validation, expiring offline authorizations and remote device revocation.
4. Privacy-preserving logging, encrypted backups and safe migration from any unencrypted SQLite store.
5. Independent clinical, legal and security review.

Official documentation: https://pub.dev/documentation/powersync/latest/powersync/EncryptionOptions-class.html
