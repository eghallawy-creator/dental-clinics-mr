# Mobile and desktop release readiness

## Implemented in PR #47
- Flutter client: `apps/clinic_app`; shared Android/iOS/Windows codebase.
- Flutter stable 3.50.1 (bundled Dart 3.14.0), app minimum Dart 3.13.0, PowerSync Dart 2.6.2 and material_ui 1.11.1.
- Arabic app shell, session persistence through OS-backed secure storage, API client and existing clinical/financial UI routes. API URL validation now runs before credentials are sent: HTTPS is required except for localhost loopback development endpoints.
- Automated Flutter static analysis and unit/widget tests.
- Android API 36 emulator QA: debug APK build, install, Maestro UI flow, secure-storage integration test.
- iOS Simulator QA: app build/install, Maestro UI flow, secure-storage integration test.
- Windows x64 QA: generate native scaffold, brand CMake/EXE/resource/window metadata as Dental Clinics MR, run secure-storage integration test, build release executable and package unsigned portable QA output.
- Protected Windows release workflow: build a production-configured x64 release, Authenticode-sign and verify every EXE/DLL with SHA-256 plus RFC 3161 timestamp, package a signed portable ZIP and publish its SHA-256 checksum as a private workflow artifact. This is not an MSIX installer or Microsoft Store submission.
- Maestro CLI 2.12.1 pinned; archive SHA-256 checked before extraction.
- Fastlane 2.242.0 pinned in Gemfile and QA lanes.
- Android generated manifest: Arabic label, Android OS backup disabled; Gradle compile SDK >=36 and target SDK 36.
- iOS generated Runner project: Keychain entitlement and Arabic display name.
- Physical-device helper scripts for Android and iOS exist; Android uses `adb reverse` for the local API loopback. These require operator-run hardware validation.
- Workflow uses immutable action SHAs and read-only repository permissions.

## Current CI state — 2026-11-22
Latest observed mobile workflow run: [run #100](https://github.com/eghallawy-creator/dental-clinics-mr/actions/runs/45041684079).
Run #100 failed before any step ran; the failed job has no runner allocation, step records or downloadable logs. Android/iOS/Windows were skipped. Backend CI, Flutter client tests, API smoke/tenant isolation and web CI on the same commit also failed before steps. A prior retry of run #91 failed with the same signature. This is a shared GitHub Actions runner/account/policy blocker, not evidence of application test failures. Confirm the repository/organization Actions policy, hosted-runner quota and billing state before treating this as a code failure. No passing result is claimed for this workflow.

The PR remains Draft. No merge to main, release signing, store upload, or clinical deployment is authorized by this work.

## Flutter/iOS compatibility baseline

Flutter 3.50.1 bundles Dart 3.14.0. The app minimum Dart SDK is 3.13.0 because the selected official `material_ui` 1.11.1 package requires Dart 3.13 or later. Flutter 3.50's supported iOS deployment range is iOS 15–27, so the generated Xcode project and CocoaPods Podfile are both raised to iOS 15.0. See https://docs.flutter.dev/reference/supported-platforms. Apple's App Store submission policy floor of iOS 13 is not the same as the Flutter framework's supported deployment floor.

## Reproducibility and release blockers
1. Resolve GitHub Actions runner allocation / account Actions limits / repository or organization Actions policy. If hosted runners remain unavailable, provision protected self-hosted Linux, macOS and Windows runners; isolate and regularly patch them.
2. Generate and commit `apps/clinic_app/pubspec.lock` and root `Gemfile.lock` from the pinned toolchains. Then use `flutter pub get --enforce-lockfile` and `bundle exec fastlane` in CI.
3. Commit and review the generated native Android, iOS and Windows project scaffolds. The current workflow generates them during CI, so platform-specific project settings are not yet version-controlled.
4. Confirm the application ID / bundle ID `com.dentalclinics.mr` is available and registered in the actual Google Play and Apple Developer accounts.
5. Android production release requires a protected upload/release keystore, signing configuration, recovery/rotation procedure and Google Play App Signing configuration. Current Android artifact is a debug APK only.
6. iOS distribution requires Apple Developer Team, distribution certificate, provisioning profile, App Store Connect app record and protected API key/certificates. Current iOS artifact is Simulator-only, not a signed IPA.
7. Windows release needs a trusted code-signing PFX in the protected `windows-release` environment. The new `windows-portable` lane signs PE binaries and creates a signed portable ZIP, but it is not an installer or MSIX package and does not submit to Microsoft Store. Decide MSIX/Store versus signed installer/portable distribution and complete VC++ runtime/dependency validation.
8. Execute physical Android and iPhone tests on supported hardware: fresh install, upgrade, reinstall, secure-storage migration, backup/restore, key-loss, offline/online transitions, network switching and push notifications if implemented.
9. Validate Windows install/uninstall/upgrade, data-directory persistence, firewall/loopback API connectivity, auto-start/service dependency behavior and offline mode.
10. Add real API authentication and tenant isolation acceptance tests for mobile clients. The current Maestro flow uses synthetic-only local demo functionality; it does not prove production login, real PowerSync synchronization or patient-data encryption.
11. Complete independent security, privacy, backup/restore, clinical and Mauritanian data-protection acceptance reviews before any real patient data is allowed.

## Platform store policy gates
- Google Play: as of 31 August 2026, new apps and app updates must target Android 16 / API 36 or higher. The workflow explicitly configures API 36 and tests on API 36 emulator. See https://developer.android.com/google/play/requirements/target-sdk.
- Apple: uploads to App Store Connect since 28 April 2026 must be built with Xcode 26 or later using an iOS 26 SDK. The workflow selects Xcode 26.6 and verifies SDK version before iOS build. See https://developer.apple.com/news/upcoming-requirements/?id=04282026a.
- Windows: Flutter supports Store and non-Store distribution; select MSIX/Store or signed installer after deployment model is decided. See https://docs.flutter.dev/deployment/windows.

## Store metadata still required
- Final app name, Arabic/French descriptions, screenshots for phone/tablet/desktop, app icon, support URL, privacy policy URL, contact email, age rating, data safety/privacy nutrition declarations, export compliance, content rights and reviewer/demo account.
- Confirm app category and country availability; Mauritania distribution and local support details.
- Privacy policy and data handling declarations must describe actual telemetry, identifiers, encryption, retention, deletion, backups and third-party processors, not aspirational features.

## Safety
Use synthetic test records and synthetic credentials only. The app is an engineering prototype and is not approved for clinical deployment or real patient data. Passing build/smoke tests is not a security, privacy, regulatory or medical release approval.


## Fastlane release lanes prepared (not executed)

The Fastfile contains explicit fail-closed mobile lanes:
- **android release** signs an AAB with a protected upload keystore, verifies the bundle signature, and uploads only a draft to the Google Play internal track.
- **ios testflight** uses read-only Fastlane match to retrieve an existing App Store distribution certificate/profile, builds a signed IPA, and uploads only to TestFlight. It does not publish a public App Store release.

Both mobile lanes require:
- a committed and reviewed apps/clinic_app/pubspec.lock;
- a production API_BASE_URL using public HTTPS (no localhost, credentials, query or fragment);
- a unique positive BUILD_NUMBER;
- explicit CONFIRM_PLAY_UPLOAD=true or CONFIRM_TESTFLIGHT_UPLOAD=true.

Android protected configuration:
- ANDROID_KEYSTORE_BASE64
- ANDROID_STORE_PASSWORD
- ANDROID_KEY_PASSWORD
- ANDROID_KEY_ALIAS
- API_BASE_URL
- CONFIRM_PLAY_UPLOAD

Preferred Google Play authentication is Workload Identity Federation. Configure repository variables GCP_WORKLOAD_IDENTITY_PROVIDER and GCP_SERVICE_ACCOUNT; restrict the provider to this repository, refs/heads/main, workflow_dispatch events, and the exact .github/workflows/mobile-app-release.yml workflow_ref. The Android job alone receives id-token: write and uses the pinned google-github-actions/auth v3 action. Grant the federated identity access only to the dedicated Play upload service account and grant that account only Internal-testing upload permissions.

PLAY_STORE_JSON_KEY remains an optional legacy fallback only. It is a long-lived credential and should be avoided where WIF is available. If used, store it only as a protected secret, restrict permissions and rotate/revoke it.

iOS protected secrets:
- APP_STORE_CONNECT_API_KEY_ID
- APP_STORE_CONNECT_ISSUER_ID
- APP_STORE_CONNECT_API_KEY_BASE64
- APPLE_TEAM_ID
- MATCH_GIT_URL
- MATCH_PASSWORD
- IOS_BUNDLE_ID (must equal com.dentalclinics.mr)
- API_BASE_URL
- CONFIRM_TESTFLIGHT_UPLOAD

Windows protected environment (`windows-release`) secrets:
- `API_BASE_URL`
- `WINDOWS_SIGNING_CERT_BASE64` — Base64-encoded PFX with a trusted Authenticode code-signing certificate and private key.
- `WINDOWS_SIGNING_CERT_PASSWORD` — PFX password.

Optional Windows environment variable: `WINDOWS_TIMESTAMP_URL` (defaults to `http://timestamp.digicert.com`). The Windows workflow signs every EXE/DLL, verifies the signatures, creates a signed portable ZIP and SHA-256 checksum, and deletes the temporary PFX. It does not create an MSIX installer or publish to Microsoft Store.

The Android lane creates the keystore only in a temporary path outside the repository and deletes it with android/key.properties after the build. The iOS lane requires a Team App Store Connect API key and an encrypted private match repository. Keep all secrets in protected GitHub Environments; never paste them into chat or commit them.

## Maestro desktop limitation

Maestro's Flutter integration supports Android and iOS mobile apps through accessibility semantics; it does not support Flutter desktop. Windows uses Flutter integration_test on the Windows runner. This is intentional and avoids reporting an unsupported test as passing.

## Remaining release blockers

No production signing secrets, store records, Apple Developer team, Play service account, Match repository, Windows code-signing certificate or production API URL have been configured. The Fastlane release lanes are therefore prepared but not run. The automated QA ZIP remains unsigned and portable. The separate protected `windows-portable` release lane is prepared to sign every EXE/DLL and create a signed ZIP, but it has not run because the Windows signing certificate and protected environment are not configured; it does not create an MSI/MSIX installer. Store metadata, icons, screenshots, privacy declarations, age/content ratings, review instructions, and physical-device validation remain outstanding.


## Local validation performed in this environment

- Ruby syntax check of the Fastfile: passed.
- Python syntax checks: passed for the Android manifest/API 36 configurator, Android ephemeral-signing configurator, iOS Keychain entitlement/display-name configurator, and Windows product-metadata configurator.
- Synthetic fixture tests: Android API 36 patch is idempotent; Android release signing patch is idempotent for Kotlin DSL and Groovy Gradle templates and correctly escapes property values; iOS 15+ deployment target, Debug/Release/Profile Keychain entitlements and display-name patch is idempotent; Windows branding patch is idempotent.
- Full Flutter/Dart tests and platform builds were not run locally: Flutter, Dart, Fastlane, Maestro, Xcode and MSBuild are not installed in this execution environment. GitHub Actions could not allocate a hosted runner (runner_id=0), so no substitute build result is claimed.


## Manual store-release workflow prepared

A separate workflow, .github/workflows/mobile-app-release.yml, now supports workflow_dispatch only:
- choose android-internal, ios-testflight, windows-portable, both (mobile only) or all (Android+iOS+Windows);
- provide a unique positive build number;
- explicitly set confirm_upload=true;
- use protected android-release, ios-release and windows-release GitHub Environments.

Before using it, an administrator must create all three Environments, restrict deployments to the approved release branch, add required reviewers, and configure the documented secrets. Android uploads only a signed AAB as a draft to Play Internal; iOS uploads only a signed IPA to TestFlight; Windows creates a signed portable ZIP and SHA-256 checksum as a private artifact. Windows is not uploaded to Microsoft Store, and no public production rollout is automated.

GitHub only allows workflow_dispatch for a workflow present on the default branch. Because PR #47 is deliberately Draft and not merged, this release workflow cannot be dispatched from the PR branch yet. Keep it unmerged until the owner reviews and approves the release gates.


## Continuation update — 2026-11-23 10:58 UTC

### Code changes made after the previous readiness review
- The Windows PowerShell launcher now uses a typed `[Uri]` reference for URL parsing, avoiding the previous invalid out-parameter expression.
- Visit creation now consumes and persists the `operationId` already generated by the Flutter client. A clinic-scoped unique index prevents duplicate visit records; identical retries return the original record, while changed patient/dentist/tooth/note payloads return HTTP 409.
- Added `backend/Dental.Api.Tests/VisitIdempotencyTests.cs`, API smoke assertions, and the existing-database SQL migration `infra/migrations/20261123_visit_operation_idempotency.sql`.
- Existing PostgreSQL installations must apply that SQL migration before deploying the new API. The repository still does not have a complete automated EF Core migration runner.

### Latest verification
- PR #47 head: `b6f59bfbeb8c5cae4b88bf5fa2cff3e24ebffbee`.
- Mobile QA run [#128](https://github.com/eghallawy-creator/dental-clinics-mr/actions/runs/45160898669), Backend CI [#1140](https://github.com/eghallawy-creator/dental-clinics-mr/actions/runs/45160898589), and API smoke [#2797](https://github.com/eghallawy-creator/dental-clinics-mr/actions/runs/45160898667) failed before any job step ran. GitHub returned `logs_url=null` and `steps=null`; Android, iOS and Windows jobs were skipped. This provides no evidence of a compiler/test failure and no passing evidence either.
- The current execution environment does not contain Flutter, Dart, .NET, PowerShell or Docker, so the new backend code, SQL migration, Windows launcher and native builds have **not** been runtime-tested here.

### Release decision
PR #47 remains Draft. The app still lacks the integrated encrypted clinical offline/sync path, and the dependent clinical-sync, treatment-billing, appointment-queue and prescription branches have not passed the required reconciliation and tests. The current Windows output path is still an unsigned QA portable package, not a production installer. Do not enter real patient data or deploy clinically until the remaining security, privacy, tenant-isolation, backup/restore, clinical acceptance and platform release gates pass.
