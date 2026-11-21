# Native platform security requirements

The current Flutter project has not yet generated Android/iOS/Windows native
scaffolds. Before distributing an installer, review these requirements against
the generated platform files and the exact plugin version.

## flutter_secure_storage 11.2.0

- Android: minimum supported API is 23 per the upstream package. Disable Android
  app auto-backup (android:allowBackup="false") and follow the plugin's
  backup/exclusion guidance so encrypted preferences are not restored without
  the device keystore material.
- iOS/macOS: keep Keychain accessibility restrictive; do not enable shared
  access groups unless there is an explicit reviewed requirement.
- Windows: verify the secure-storage backend works under the intended signed
  installer and Windows account model.
- Web: not a target for this Flutter app. The plugin requires HTTPS or localhost
  and browser storage is not equivalent to native OS keystores.

The session vault stores only the API URL and short-lived JWT access token. The
backend currently issues a 30-minute token. There is no refresh-token rotation;
expired tokens require a fresh login. Never store a password or clinical record
in this vault.

## Still required

- SQLCipher or an equivalent encrypted local database for clinical data.
- Key provisioning, rotation, expiry, device revocation and secure deletion.
- HTTPS for every non-loopback API address.
- Android backup exclusion, iOS Keychain review and Windows secure-store tests.
- Platform-specific build/signing tests before release.
