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

The generated Android manifest is patched by `scripts/configure_android_manifest.py` to set the Arabic app label and disable OS backup, preventing Android backup/restore from separating secure-storage ciphertext from its key. The CI-generated iOS project is patched by `scripts/configure_ios_keychain_entitlements.py` to set the Arabic display name, set both Xcode and CocoaPods deployment targets to iOS 15.0 (the minimum supported by Flutter 3.50), and add the Keychain Sharing entitlements required by `flutter_secure_storage`. The iOS script fails closed if the generated Runner project does not contain the expected three build configurations.

Before production distribution, add the platform-native directories to source control after review, configure app icons, privacy usage descriptions and deployment targets, and complete device testing on supported physical Android and iPhone models.

## Safety

Use synthetic accounts and generated FAKE records only. The current app is an engineering prototype, is online-only for real clinic workflows, and is not approved for real patient data or clinical deployment. Passing this mobile smoke test is not a medical, security, or privacy release approval.


## Pinned toolchain and expanded CI coverage

- Flutter SDK is pinned to stable **3.50.1**; Flutter 3.50.1 bundles Dart **3.14.0**; the app minimum Dart SDK is **3.13.0** to satisfy `material_ui` 1.11.1 and PowerSync Dart 2.6.2.
- Maestro CLI is pinned to **2.12.1** and downloaded from its official GitHub release. CI verifies SHA-256 `54dbb0716425626604973cbb374c585ca30272375d9ce15177a1152765ddd9d7` before extraction.
- GitHub Actions dependencies are pinned to reviewed immutable commit SHAs in the workflow.
- The workflow now runs Flutter analysis, widget/unit tests, the Maestro flow, and the OS secure-storage integration test on the Android API 36 emulator and iOS Simulator. These are simulator/emulator tests, not physical-device certification.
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

Both helpers use synthetic data only. The Android helper runs `adb reverse tcp:5000 tcp:5000` so a debug app using `http://127.0.0.1:5000` can reach the developer API on the host, then runs Maestro plus the secure-storage integration test; it removes the temporary reverse mapping on exit. The iOS helper runs the secure-storage integration test on the connected physical device. Neither helper signs or uploads a store release.

The login screen validates the API origin before sending credentials: public endpoints must use HTTPS; plain HTTP is allowed only for `localhost`, `127.0.0.1` or `::1` during development. Do not use a plain-HTTP LAN IP or enter real credentials into an untrusted endpoint.


## Windows desktop QA (x64)

The CI workflow now generates the Windows runner scaffold, runs the OS secure-storage integration test on the Windows desktop target, builds a Release executable, and uploads an unsigned portable ZIP. Local equivalent on Windows 10/11 with Visual Studio 2022 C++ desktop workload:

```powershell
cd apps/clinic_app
flutter create --platforms=windows --org=com.dentalclinics --project-name=mr --no-pub .
cd ../..
python3 scripts/configure_windows_metadata.py
cd apps/clinic_app
flutter pub get
flutter doctor -v
flutter test integration_test/device_smoke_test.dart -d windows --reporter expanded
flutter build windows --release
```

Output is under `build/windows/x64/runner/Release`. The folder must be distributed together with its DLLs, data directory and required runtime dependencies; copying only the EXE is not sufficient. The current CI QA ZIP is unsigned and is not an installer.

### Protected Windows signed portable release

The manual `.github/workflows/mobile-app-release.yml` workflow supports `windows-portable` and `all` targets. On a protected `windows-release` environment it builds the production-configured Windows x64 app, signs every `.exe` and `.dll` with Windows SDK SignTool using SHA-256 and an RFC 3161 timestamp, verifies each signature, creates a signed portable ZIP and emits a SHA-256 checksum. The signed ZIP is a portable distribution artifact, not an MSI/MSIX installer and not a Microsoft Store submission.

Required protected environment secrets:
- `API_BASE_URL` — public HTTPS API endpoint.
- `WINDOWS_SIGNING_CERT_BASE64` — Base64-encoded PFX containing a trusted code-signing certificate and private key.
- `WINDOWS_SIGNING_CERT_PASSWORD` — PFX password.

Optional environment variable: `WINDOWS_TIMESTAMP_URL` (defaults to `http://timestamp.digicert.com`). Keep the PFX and password only in the protected environment; the workflow deletes the temporary PFX after signing. Test the signed package on clean Windows 10/11 machines before distribution.

## Store submission SDK requirements (current)

- Google Play new apps and updates: target Android API 36 or higher from 31 August 2026. The Android QA scaffold patch sets compileSdk at least 36 and targetSdk 36; CI uses an API 36 emulator.
- App Store Connect: uploads since 28 April 2026 must be built with Xcode 26+ and iOS 26 SDK. The CI iOS job selects Xcode 26.6 and verifies the SDK before compiling. Flutter 3.50.1 supports iOS 15–27; this app therefore targets iOS 15.0 even though Apple's submission-policy minimum is iOS 13.
- These policy-compliant SDK settings do not make the builds store-ready: production signing, store records, privacy declarations, assets, metadata and device testing remain mandatory.



## Maestro platform boundary

Maestro's Flutter automation is supported on Android and iOS mobile apps through the accessibility/semantics tree. It does not support Flutter desktop. Windows acceptance therefore uses Flutter integration_test on the Windows desktop runner; do not add a fake Maestro Windows job.

## Gated Fastlane store-release lanes

The Fastfile now defines two explicitly gated release lanes:

- `fastlane android release`: creates a signed AAB, verifies its signature, then uploads a **draft** to the Google Play **internal** track only.
- `fastlane ios testflight`: retrieves existing distribution credentials using read-only `match`, builds a signed IPA, then uploads it to TestFlight only. It does not submit a public App Store release.

Both lanes require `CONFIRM_*_UPLOAD=true`, a production `API_BASE_URL` using public HTTPS, and committed `apps/clinic_app/pubspec.lock` and root `Gemfile.lock`. The lane fails closed when the lockfile or required credentials are missing.

Android protected configuration:
- ANDROID_KEYSTORE_BASE64
- ANDROID_STORE_PASSWORD
- ANDROID_KEY_PASSWORD
- ANDROID_KEY_ALIAS
- API_BASE_URL — production HTTPS API endpoint, not localhost.
- CONFIRM_PLAY_UPLOAD=true — set only by the protected manual release workflow after explicit dispatch confirmation.

Preferred Google Play authentication: **Workload Identity Federation (WIF), with no long-lived JSON key**.

Set these GitHub repository variables:
- GCP_WORKLOAD_IDENTITY_PROVIDER — full Workload Identity Provider resource name.
- GCP_SERVICE_ACCOUNT — dedicated service-account email linked to the Play Console app.

The Android release job requests id-token: write only for this job and uses the pinned google-github-actions/auth v3 action to create an Application Default Credentials file for Fastlane. Restrict the provider's attribute condition to the exact repository and approved release ref:
- Repository: eghallawy-creator/dental-clinics-mr
- Ref: refs/heads/main

Grant the federated principal permission to impersonate only the dedicated service account. Grant that service account only the Google Play Console permissions needed to upload to Internal testing; do not grant production-release permission unless separately approved.

Example WIF setup (replace the project and service-account placeholders; do not commit generated credentials):

~~~bash
export GCP_PROJECT_ID="<your-google-cloud-project-id>"
export GCP_PROJECT_NUMBER="$(gcloud projects describe "$GCP_PROJECT_ID" --format='value(projectNumber)')"
export WIF_POOL_ID="github-actions"
export WIF_PROVIDER_ID="dental-clinics-mr"
export GCP_SERVICE_ACCOUNT="dental-clinics-play-upload@$GCP_PROJECT_ID.iam.gserviceaccount.com"

gcloud iam service-accounts create dental-clinics-play-upload --project="$GCP_PROJECT_ID"

gcloud iam workload-identity-pools create "$WIF_POOL_ID" \
  --project="$GCP_PROJECT_ID" --location="global" \
  --display-name="GitHub Actions"

gcloud iam workload-identity-pools providers create-oidc "$WIF_PROVIDER_ID" \
  --project="$GCP_PROJECT_ID" --location="global" \
  --workload-identity-pool="$WIF_POOL_ID" \
  --display-name="Dental Clinics MR GitHub release" \
  --issuer-uri="https://token.actions.githubusercontent.com" \
  --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.ref=assertion.ref" \
  --attribute-condition="assertion.repository == 'eghallawy-creator/dental-clinics-mr' && assertion.ref == 'refs/heads/main' && assertion.event_name == 'workflow_dispatch' && assertion.workflow_ref == 'eghallawy-creator/dental-clinics-mr/.github/workflows/mobile-app-release.yml@refs/heads/main'"

gcloud iam service-accounts add-iam-policy-binding "$GCP_SERVICE_ACCOUNT" \
  --project="$GCP_PROJECT_ID" \
  --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/$GCP_PROJECT_NUMBER/locations/global/workloadIdentityPools/$WIF_POOL_ID/attribute.repository/eghallawy-creator/dental-clinics-mr"

gcloud iam workload-identity-pools providers describe "$WIF_PROVIDER_ID" \
  --project="$GCP_PROJECT_ID" --location="global" \
  --workload-identity-pool="$WIF_POOL_ID" --format="value(name)"
~~~

Add the final provider resource name as the GCP_WORKLOAD_IDENTITY_PROVIDER repository/environment variable and the service-account email as GCP_SERVICE_ACCOUNT. Separately invite that service account in Play Console with only the app-level Internal-testing permissions required for uploads. The provider condition intentionally rejects dispatches from branches other than main.

**Fallback only:** PLAY_STORE_JSON_KEY may contain a Google service-account JSON key if WIF is not configured. This is a long-lived credential: store it only as a protected secret, restrict its Play Console permissions, rotate it and revoke it when no longer needed. Never commit it.

The Fastlane lane prefers GOOGLE_APPLICATION_CREDENTIALS from WIF when present; otherwise it requires the JSON fallback. The Android signing script writes the upload keystore to a temporary path outside the repository, creates ignored android/key.properties, and removes both after the run. Never commit a keystore, password, service-account JSON or key.properties.

iOS protected secrets:
- `APP_STORE_CONNECT_API_KEY_ID`
- `APP_STORE_CONNECT_ISSUER_ID`
- `APP_STORE_CONNECT_API_KEY_BASE64`
- `APPLE_TEAM_ID`
- `MATCH_GIT_URL`
- `MATCH_PASSWORD`
- `IOS_BUNDLE_ID=com.dentalclinics.mr`
- `API_BASE_URL`
- `CONFIRM_TESTFLIGHT_UPLOAD=true`

For a private HTTPS match repository, add its Git authentication as a protected secret. Use a Team App Store Connect API key with provisioning permissions. Never paste any of these credentials into chat or commit them.

No production signing keys, Play service-account credentials, Apple team/API credentials, Match repository, Windows code-signing certificate, or store records are currently configured. The release lanes are prepared but **not executed**. Store listing metadata, icons, screenshots, privacy policy, privacy/data-safety declarations, age/content ratings, review access and physical-device acceptance remain release blockers.


### Manual protected store workflow

After PR #47 is reviewed and merged to the default branch, use .github/workflows/mobile-app-release.yml through GitHub Actions → Run workflow. Select the destination, enter a unique positive build number and explicitly confirm the upload. The workflow requires the protected android-release or ios-release Environment, with required reviewers and the documented secrets configured. Android uploads to Play Internal as a draft; iOS uploads to TestFlight. It does not publish a public production release.

The workflow cannot be dispatched from this Draft PR branch: GitHub requires workflow_dispatch definitions to exist on the default branch. Do not merge just to enable it; merge only after owner approval and all release gates pass.


### Generate and commit dependency lockfiles

Run once on a working machine with the pinned toolchain, review the generated diffs, and commit both lockfiles before any signed release:

~~~bash
cd apps/clinic_app
flutter pub get
cd ../..
bundle lock
git diff -- apps/clinic_app/pubspec.lock Gemfile.lock
git ls-files --error-unmatch apps/clinic_app/pubspec.lock Gemfile.lock
~~~

Do not use pub upgrade for this release-preparation step. The release workflow checks that both lockfiles are tracked by Git; it will reject a lockfile generated ephemerally during the same CI run.
