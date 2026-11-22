# Mobile release readiness

## Automated QA
- The reusable workflow `.github/workflows/mobile-app-qa.yml` runs Flutter analyze and unit/widget tests before Android and iOS simulator jobs.
- Android QA builds a debug APK, installs it on API 34 emulator, and runs the project Maestro flow.
- iOS QA builds a Simulator app, installs it on an available iPhone Simulator, and runs the same Maestro flow.
- `scripts/test-android-physical.sh` runs the Maestro flow against one explicitly authorized physical Android device.
- `apps/clinic_app/integration_test/device_smoke_test.dart` is intended for a connected physical Android/iOS device and verifies the app shell and OS secure-storage round trip using synthetic data only.

## Local commands
```bash
cd apps/clinic_app
flutter pub get
flutter analyze --fatal-infos
flutter test --reporter expanded
flutter test integration_test/device_smoke_test.dart -d <DEVICE_ID>
```

Android physical-device Maestro:
```bash
flutter build apk --debug
chmod +x scripts/test-android-physical.sh
ANDROID_SERIAL=<DEVICE_ID> ./scripts/test-android-physical.sh
```

## Release gates not yet authorized/configured
The current repository state does not establish that production signing assets or store accounts are configured. Do not attempt a store upload until all of the following are independently verified:
- Android application ID is reserved in the intended Google Play developer account; release keystore and recovery copy exist; signing secrets are stored in a protected GitHub Environment.
- Apple Developer team, App Store Connect app record, bundle identifier, distribution certificate and App Store provisioning profile exist.
- iOS Keychain entitlements use the correct application/team keychain access group. A placeholder empty entitlement array is not proof of a valid production signing entitlement.
- Native Android/iOS projects are reviewed and committed rather than generated ad hoc during each CI run.
- Dependency lockfiles are committed, CI actions are pinned to reviewed immutable SHAs, and release version/build-number uniqueness is enforced.
- Physical-device tests are executed on supported Android and iPhone hardware.
- Security, privacy, backup/restore, offline, synchronization, and clinical-data acceptance tests pass before any real patient data is allowed.

## Hosted runner blocker
A previous repository run (Mobile app build and install QA, run 17) failed with jobs having no steps/logs and no assigned hosted runner. This is not evidence of an application test failure. GitHub Actions hosted-runner eligibility, billing/usage, repository policy, or organization policy must be checked by a repository administrator. If hosted runners remain unavailable, provision appropriately secured self-hosted Linux and macOS runners; iOS build/signing requires macOS with Xcode.

## Safety
Only synthetic test records and test credentials may be used. This prototype is not approved for clinical deployment. The CI pipeline does not authorize a production release or automatically merge changes to main.
