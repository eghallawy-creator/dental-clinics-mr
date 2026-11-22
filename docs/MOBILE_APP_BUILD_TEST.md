# Mobile app build and installation QA

## Current scope

The Flutter client remains the single shared Android/iOS application. This QA pipeline generates the missing native platform scaffold at build time, creates an Android debug APK, creates an iOS Simulator app, installs each build on an emulator/simulator, and runs the same Maestro UI smoke flow on both platforms.

- Proposed Android application ID / iOS bundle ID: `com.dentalclinics.mr`.
- App display name: `عيادات الأسنان MR` on both platforms.
- Flutter project: `apps/clinic_app`.
- Fastlane version used by CI: `2.242.0` (MIT).
- Maestro UI test flow: `.maestro/flows/clinic-app-smoke.yaml` (Apache-2.0 CLI; flow is project-owned YAML).
- Flutter Action: `subosito/flutter-action`, pinned to commit `4cab68ce0f1c7c924f688bff4792e044f1aeb30c` (MIT).

The workflow is triggered for relevant pull requests or manually with `workflow_dispatch`. It uploads the Android APK, iOS Simulator `.app`, and Maestro diagnostics as GitHub Actions artifacts for seven days.

## Local build commands

Generate the Android platform scaffold, set its Arabic display label and disable OS backup for secure-storage safety, then build a debug APK:

```bash
cd apps/clinic_app
flutter create --platforms=android --org=com.dentalclinics --project-name=mr --no-pub .
cd ../..
python3 scripts/configure_android_manifest.py
cd apps/clinic_app
flutter pub get
flutter build apk --debug
```

Generate the iOS scaffold and build for the iOS Simulator (macOS + Xcode required):

```bash
cd apps/clinic_app
flutter create --platforms=ios --org=com.dentalclinics --project-name=mr --no-pub .
cd ../..
python3 scripts/configure_ios_keychain_entitlements.py
cd apps/clinic_app
flutter pub get
flutter build ios --simulator --debug
```

Run the Fastlane QA lanes from the repository root after installing Fastlane 2.242.0:

```bash
fastlane android qa
fastlane ios simulator
```

Install Maestro using its official installer, then run:

```bash
maestro test .maestro/flows/clinic-app-smoke.yaml
```

## What the smoke test proves

The flow verifies the Arabic login screen and privacy warning, confirms that secure session restoration did not fail, opens the FAKE-only offline lab, inserts and reads one local Drift/SQLite record, inserts and reads one PowerSync `localOnly` event, and creates/verifies/deletes the synthetic device key through OS-backed secure storage. It does not log in to a real backend, use real patient information, prove production encryption, or validate remote synchronization.

## Physical-device and store release gates

### Android

The current workflow produces a **debug APK** for emulator and controlled device installation. It is not a Play Store release. A production AAB requires a release keystore, protected signing configuration, key rotation/recovery procedures, and a separate release workflow. Never commit a keystore or signing password.

### iPhone

The current workflow builds and installs an **iOS Simulator app**. It does not produce a distribution-signed IPA and cannot be installed on a physical iPhone. Physical iPhone installation/TestFlight requires an Apple Developer team, a confirmed unique bundle ID, signing certificate, provisioning profile, and App Store Connect credentials stored as protected GitHub secrets. None are present in this repository, so no signing or upload is attempted.

The generated Android manifest is patched by `scripts/configure_android_manifest.py` to set the Arabic app label and disable OS backup, preventing Android backup/restore from separating secure-storage ciphertext from its key. The CI-generated iOS project is patched by `scripts/configure_ios_keychain_entitlements.py` to set the Arabic display name and add the Keychain Sharing entitlements required by `flutter_secure_storage`. The iOS script fails closed if the generated Runner project does not contain the expected three build configurations.

Before production distribution, add the platform-native directories to source control after review, configure app icons, privacy usage descriptions and deployment targets, and complete device testing on supported physical Android and iPhone models.

## Safety

Use synthetic accounts and generated FAKE records only. The current app is an engineering prototype, is online-only for real clinic workflows, and is not approved for real patient data or clinical deployment. Passing this mobile smoke test is not a medical, security, or privacy release approval.


## Pinned toolchain and expanded CI coverage

- Flutter SDK is pinned to stable **3.50.1**; the app's minimum Dart SDK is **3.10.0**, matching the PowerSync Dart 2.6.2 package constraint.
- Maestro CLI is pinned to **2.12.1** and downloaded from its official GitHub release. CI verifies SHA-256 `54dbb0716425626604973cbb374c585ca30272375d9ce15177a1152765ddd9d7` before extraction.
- GitHub Actions dependencies are pinned to reviewed immutable commit SHAs in the workflow.
- The workflow now runs Flutter analysis, widget/unit tests, the Maestro flow, and the OS secure-storage integration test on the Android API 34 emulator and iOS Simulator. These are simulator/emulator tests, not physical-device certification.
- Run `flutter test integration_test/device_smoke_test.dart -d <DEVICE_ID>` on a connected physical Android or iPhone from a machine with the relevant platform toolchain.

## Reproducibility gap still open

At this revision, `apps/clinic_app/pubspec.lock` and the root `Gemfile.lock` are not present in the repository. A hosted runner must resolve the dependencies once, the generated lockfiles must be reviewed and committed, and the release workflow must then use `flutter pub get --enforce-lockfile` and `bundle exec fastlane`. Do not call the mobile release reproducible until this is done.


## Physical-device smoke commands

For one authorized physical Android device (USB debugging enabled):

```bash
flutter build apk --debug
ANDROID_SERIAL=<DEVICE_ID> ./scripts/test-android-physical.sh
```

On macOS with Xcode and a connected, trusted physical iPhone, configure the Runner signing team in Xcode, then run:

```bash
IOS_DEVICE_ID=<PHYSICAL_DEVICE_UDID> ./scripts/test-ios-physical.sh
```

Both helpers use synthetic data only. The Android helper runs Maestro plus the secure-storage integration test; the iOS helper runs the secure-storage integration test on the connected physical device. Neither helper signs or uploads a store release.


## Windows desktop QA (x64)

The CI workflow now generates the Windows runner scaffold, runs the OS secure-storage integration test on the Windows desktop target, builds a Release executable, and uploads an unsigned portable ZIP. Local equivalent on Windows 10/11 with Visual Studio 2022 C++ desktop workload:

```powershell
cd apps/clinic_app
flutter create --platforms=windows --org=com.dentalclinics --project-name=mr --no-pub .
flutter pub get
flutter doctor -v
flutter test integration_test/device_smoke_test.dart -d windows --reporter expanded
flutter build windows --release
```

Output is under `build/windows/x64/runner/Release`. The folder must be distributed together with its DLLs, data directory and required runtime dependencies; copying only the EXE is not sufficient. The current CI ZIP is unsigned and is not an installer.

## Store submission SDK requirements (current)

- Google Play new apps and updates: target Android API 36 or higher from 31 August 2026. The Android QA scaffold patch sets compileSdk at least 36 and targetSdk 36; CI uses an API 36 emulator.
- App Store Connect: uploads since 28 April 2026 must be built with Xcode 26+ and iOS 26 SDK. The CI iOS job selects Xcode 26.6 and verifies the SDK before compiling.
- These policy-compliant SDK settings do not make the builds store-ready: production signing, store records, privacy declarations, assets, metadata and device testing remain mandatory.

