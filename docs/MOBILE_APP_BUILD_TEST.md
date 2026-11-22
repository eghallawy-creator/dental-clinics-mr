# Mobile app build and installation QA

## Current scope

The Flutter client remains the single shared Android/iOS application. This QA pipeline generates the missing native platform scaffold at build time, creates an Android debug APK, creates an iOS Simulator app, installs each build on an emulator/simulator, and runs the same Maestro UI smoke flow on both platforms.

- Proposed Android application ID / iOS bundle ID: `com.dentalclinics.mr`.
- App display name: `عيادات الأسنان MR` on both platforms.
- Flutter project: `apps/clinic_app`.
- Fastlane version used by CI: `2.242.0` (MIT).
- Maestro CLI: `2.12.1`, downloaded from the versioned upstream release and verified against its published SHA-256 manifest in CI (Apache-2.0).
- Maestro UI test flow: `.maestro/flows/clinic-app-smoke.yaml` (project-owned YAML).
- Flutter Action: `subosito/flutter-action`, pinned to commit `4cab68ce0f1c7c924f688bff4792e044f1aeb30c` (MIT).

The workflow is triggered for relevant pull requests or manually with `workflow_dispatch`. It uploads the Android APK, iOS Simulator `.app`, and Maestro diagnostics as GitHub Actions artifacts for seven days. Maestro is version-pinned and checksum-verified; CI does not pipe an unpinned installer script into the shell.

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
