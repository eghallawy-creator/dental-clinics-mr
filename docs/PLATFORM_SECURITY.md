# Native platform security requirements

The current Flutter project has not yet generated Android/iOS/Windows native
scaffolds. Before distributing an installer, review these requirements against
the generated platform files and exact plugin version.

## flutter_secure_storage 11.2.0

- Android: minimum supported API is 23 per the upstream package. Disable Android
  app auto-backup (`android:allowBackup="false"`) and follow the plugin's
  backup/exclusion guidance so encrypted preferences are not restored without
  device keystore material.
- iOS/macOS: keep Keychain accessibility restrictive; do not enable shared
  access groups without an explicit reviewed requirement.
- Windows: verify the secure-storage backend under the intended signed installer
  and Windows account model.
- Web: not a target for this Flutter app. Browser storage is not equivalent to
  native OS key stores.

## Session and backend boundary

The session vault stores only the API URL and short-lived JWT access token.
The backend issues a 30-minute token. There is no refresh-token rotation;
expired tokens require a fresh login. Never store a password or clinical record
in this vault.

The API runtime uses the PostgreSQL `dental_app` role and transaction-local
RLS context. A platform-admin token is scoped to the reserved all-zero clinic
identifier and the `platform_admin` role. PostgreSQL RLS permits that role to
read platform metadata and aggregate staff counts only; clinic-owned clinical
tables still match no clinic ID and remain invisible. Clinic roles cannot read
platform identity or audit tables. The API does not rely on EF
`IgnoreQueryFilters()` for cross-clinic reporting.

## Still required

- SQLCipher or equivalent encrypted local clinical database.
- Key provisioning, rotation, expiry, device revocation and secure deletion.
- HTTPS for every non-loopback API address.
- Android backup exclusion, iOS Keychain review and Windows secure-store tests.
- Platform-specific build/signing tests before release.
- Independent backend/database security review and privacy/legal approval.
