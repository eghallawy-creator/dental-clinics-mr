# Mobile release readiness

## Automated QA implemented
- Reusable workflow: `.github/workflows/mobile-app-qa.yml` supports pull requests and `workflow_call`.
- Flutter SDK is pinned to stable 3.50.1. The app declares Dart SDK >=3.10.0 because PowerSync 2.6.2 requires Dart ^3.10.0.
- Static gate: `flutter analyze --fatal-infos` and `flutter test --reporter expanded`.
- Android gate: debug APK build, API 34 emulator installation, Maestro UI flow, and `integration_test/device_smoke_test.dart` against Android Keystore-backed secure storage.
- iOS gate: Simulator build and installation, Maestro UI flow, and the same integration test against the iOS Keychain.
- Maestro CLI 2.12.1 is pinned and its official release archive SHA-256 is verified before extraction.
- GitHub Actions dependencies are pinned to immutable commit SHAs.
- `scripts/test-android-physical.sh` runs the Maestro flow and the OS secure-storage integration test against exactly one explicitly authorized physical Android device.
- `scripts/test-ios-physical.sh` runs the OS secure-storage integration test against one explicitly selected, connected physical iPhone on macOS/Xcode.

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

# macOS + Xcode + a trusted physical iPhone
IOS_DEVICE_ID=<PHYSICAL_DEVICE_UDID> ./scripts/test-ios-physical.sh
```

## Validation state
- Source and workflow configuration have been updated, but the newest GitHub Actions runs have failed before runner assignment (runner ID 0, no steps, no logs). No application test is claimed as passing from those runs.
- Earlier CI logs demonstrated that Android debug APK and iOS Simulator builds/installations can complete; Maestro exposed a Keychain/session issue and an accessibility selector issue. The workflow now configures the upstream-documented Keychain Sharing entitlement and explicit Semantics containers, but the corrected tests still require a real runner execution.
- Physical Android and physical iPhone tests have not been executed here. Simulator/emulator tests do not replace them.

## Release blockers
1. Resolve GitHub Actions hosted-runner allocation. Check repository Actions policy, account Actions usage/spending limit, and organization runner policy; otherwise provision secured self-hosted Linux and macOS runners.
2. Generate and commit `apps/clinic_app/pubspec.lock` and root `Gemfile.lock`. Then enforce locked dependency resolution in CI.
3. Reserve and verify the application ID/bundle ID in the actual Google Play and Apple Developer accounts.
4. Review and commit the native Android/iOS projects rather than generating them ad hoc in CI; set app icons, deployment targets, privacy descriptions, and platform backup exclusions.
5. Android production distribution requires a protected release keystore and recovery procedure in a protected GitHub Environment. The current artifact is a debug APK only.
6. Physical iPhone/TestFlight requires an Apple Developer team, distribution certificate, provisioning profile, App Store Connect record, and protected signing credentials. The current artifact is a Simulator app only.
7. Execute physical-device tests on supported Android and iPhone models; validate upgrade, reinstall, secure-storage migration, backup/restore, and key-loss behavior.
8. Complete independent security, privacy, backup/restore, offline/synchronization, clinical and Mauritanian data-protection acceptance reviews before real patient data is permitted.

## Safety
Only synthetic test records and synthetic credentials may be used. This prototype is not approved for clinical deployment. The CI pipeline does not authorize store upload, automatic merge, or real-patient use. No signing secrets are present or added.


## Physical iPhone execution requirements

The iOS helper requires macOS, Xcode command-line tools, Flutter 3.50.1, a connected/unlocked/trusted iPhone, its exact UDID in `IOS_DEVICE_ID`, and a valid development signing team selected for the Runner target. It verifies the device with `xcrun devicectl` before running the integration test. The helper does not provision certificates, create an App Store record, or upload an IPA.
