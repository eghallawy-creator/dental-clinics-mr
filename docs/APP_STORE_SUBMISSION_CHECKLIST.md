# App store submission checklist — Dental Clinics MR

This document is a preparation checklist, not evidence that the application has been accepted by a store. The current Flutter client remains a synthetic-data prototype and is not approved for real patient information or clinical deployment.

## Shared identity and release controls

- [ ] Confirm that the proposed application identifier **com.dentalclinics.mr** is available and permanently reserve it in Google Play Console and Apple Developer.
- [ ] Confirm the final product name in Arabic and French, legal publisher/developer name, support contact and public website.
- [ ] Select and publish a production API origin. Release lanes reject localhost and non-HTTPS API_BASE_URL values.
- [ ] Commit reviewed Flutter and Ruby lockfiles; release lanes refuse to build without pubspec.lock.
- [ ] Define version and monotonic build-number policy; keep release artifacts, symbols, checksums and signing-certificate fingerprints in controlled storage.
- [ ] Create protected GitHub Environments with required reviewers and least-privilege secrets.
- [ ] Perform a privacy/security review of all telemetry, identifiers, logs, crash reporting, storage, sync, backup, retention and deletion behavior.

## Google Play Console — Android

### Developer account and app record

- [ ] Verify Play Console developer account and legal publisher identity.
- [ ] Create the app record using the confirmed package ID; configure app name, default language and distribution countries.
- [ ] For the first Fastlane integration, complete the initial app setup and first AAB upload manually in Play Console; Fastlane supply expects an app that has already received an initial build.
- [ ] Enable Play App Signing and securely back up the upload keystore and recovery material.
- [ ] Create a dedicated Play upload service account and configure GitHub Workload Identity Federation restricted to this repository, refs/heads/main, workflow_dispatch events and the exact mobile-app-release.yml workflow_ref. Prefer WIF so no long-lived JSON key is stored in GitHub.
- [ ] If WIF cannot be used, store the service-account JSON only as the optional protected PLAY_STORE_JSON_KEY fallback; limit permissions and rotate/revoke it.
- [ ] Store ANDROID_KEYSTORE_BASE64, ANDROID_STORE_PASSWORD, ANDROID_KEY_PASSWORD and ANDROID_KEY_ALIAS as protected secrets. Never commit the JKS or key.properties.
- [ ] Verify targetSdk 36 or higher and 64-bit release output before submission. Google Play's API 36 requirement for new apps and updates began 31 August 2026.
- [ ] Validate the signed AAB and signing certificate fingerprint against the documented upload key.

### Store listing and policy declarations

- [ ] App icon (512 × 512), feature graphic, phone screenshots and tablet screenshots where supported.
- [ ] Localized Arabic and French app title, short description and full description.
- [ ] Public privacy-policy URL and support contact.
- [ ] App category, content rating questionnaire and target audience.
- [ ] Data Safety declaration based on actual data flows, including patient identifiers, health/clinical information, device identifiers, diagnostics, backups, third-party processors and retention.
- [ ] Health-app / medical functionality declarations, if prompted by Play Console.
- [ ] Ads declaration and permissions declaration.
- [ ] App access instructions and a dedicated synthetic reviewer account if login is required.
- [ ] Account deletion / data deletion flow and public instructions if accounts can be created.
- [ ] Confirm all declared permissions are necessary and explained in-app.

### Release progression

- [ ] Upload only to Internal testing first (the Fastlane lane uses a draft internal release).
- [ ] Test install, upgrade, rollback/reinstall, offline behavior, sync recovery, notifications (if implemented), storage migration and account deletion on real devices.
- [ ] Collect tester feedback and resolve all blockers.
- [ ] Complete closed/open testing requirements shown in the actual Play Console account.
- [ ] Submit production rollout manually after review approval; the current Fastlane lane does not publish to production.

## Apple Developer / App Store Connect — iOS

### Developer account, app record and signing

- [ ] Enroll/verify the Apple Developer Program team and legal seller identity.
- [ ] Register the explicit Bundle ID in the Developer portal and create the App Store Connect app record.
- [ ] Confirm the Bundle ID matches **com.dentalclinics.mr** exactly.
- [ ] Create a Team App Store Connect API key with provisioning permissions; securely store key ID, issuer ID and base64 .p8 content.
- [ ] Set up a private encrypted Fastlane match repository and MATCH_PASSWORD. Use read-only match in CI; create/rotate certificates and profiles through a controlled maintainer workflow.
- [ ] Set APPLE_TEAM_ID, MATCH_GIT_URL and IOS_BUNDLE_ID in the protected macOS release environment.
- [ ] Build with Xcode 26 or later and the iOS 26 SDK. Current CI selects Xcode 26.6.
- [ ] Confirm the minimum deployment target is iOS 13 or later, as required for App Store Connect uploads since 9 September 2026.
- [ ] Use unique build numbers and verify the distribution-signed IPA before TestFlight upload.

### App Store listing and privacy

- [ ] App name, subtitle, localized Arabic/French descriptions, keywords and category.
- [ ] App icon and current iPhone/iPad screenshots for required display sizes.
- [ ] Support URL, public privacy-policy URL and contact information.
- [ ] App Privacy details describing all collected data and all third-party SDKs/processors.
- [ ] Updated age-rating questionnaire and content declarations.
- [ ] Export-compliance / encryption questions answered accurately.
- [ ] Reviewer notes and working synthetic demo account; ensure the review team can reach the production/staging API.
- [ ] Account deletion and data deletion path, where applicable.
- [ ] Accessibility, localization, permission prompts and iPad layout reviewed.
- [ ] Verify app behavior when the backend is unavailable; do not present an unreachable 127.0.0.1 endpoint as a production service.

### Release progression

- [ ] Upload to TestFlight using the Fastlane ios testflight lane after explicit CONFIRM_TESTFLIGHT_UPLOAD=true.
- [ ] Test on physical iPhone models and supported iOS versions; simulator testing is not enough.
- [ ] Complete internal/external TestFlight review and gather feedback.
- [ ] Resolve privacy, security, stability and review feedback.
- [ ] Submit the public App Store release manually after approval. The current lane only uploads to TestFlight.

## Windows distribution

- [ ] Decide between Microsoft Store distribution (MSIX/MSIXBundle) and direct distribution (signed installer).
- [ ] For Microsoft Store, reserve the product in Partner Center and retrieve the exact package identity, publisher and display name.
- [ ] Complete the first Microsoft Store submission manually in Partner Center; only then enable automated Store submissions through CI.
- [ ] If using MSIX for Microsoft Store, ensure the package version's fourth/revision component is 0, as required by Microsoft's versioning rules.
- [ ] For direct distribution, obtain a trusted Authenticode code-signing certificate and sign the installer and binaries.
- [ ] Add app icon, file/product version metadata, publisher metadata and installer/uninstaller.
- [ ] Replace the generated Dental Clinics MR CompanyName/LegalCopyright placeholder with the registered legal publisher name if it differs.
- [ ] Validate the complete Release directory including all DLLs, data files and VC++ runtime dependencies.
- [ ] Test fresh install, upgrade, uninstall, persistent data directory, firewall/loopback access, offline behavior and recovery.
- [ ] Run Windows App Certification Kit for Store packages.
- [ ] Do not distribute the current unsigned portable ZIP as a production installer.

## Mandatory clinical-data release gate

The current client contains a FAKE-only offline lab that explicitly states its local demo records are unencrypted and not synchronized to a real service. The app also warns against entering real patient data. Before any clinical launch, prove through separate acceptance evidence:

- tenant isolation and authorization on the real API;
- production PowerSync authentication, encrypted local database and sync rules;
- conflict handling, idempotency, offline queueing and re-authentication;
- encrypted medical attachment upload/download, interrupted transfer and malware scanning;
- key rotation, secure backup/restore, key-loss and device replacement behavior;
- audit logging, access review, retention, deletion and breach-response procedures;
- clinic-by-clinic acceptance with synthetic data, then formally authorized clinical pilot.

No store listing or successful binary upload substitutes for these controls.
