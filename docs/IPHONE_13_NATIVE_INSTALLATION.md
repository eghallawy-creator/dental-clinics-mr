# Install Dental Clinics MR on a physical iPhone (including iPhone 13)

This is a **native Flutter iOS app** workflow. It does not use a website, PWA, Vercel, or an App Store upload.

## What is required

- A Mac with a supported Xcode installation and Flutter 3.50.1.
- A USB connection to the iPhone, with **Trust This Computer** accepted.
- An Apple Account signed in under Xcode > Settings > Accounts.
- The iPhone's UDID.
- A test API reachable from the iPhone through HTTPS with a certificate trusted by iOS. Do not use real patient data.

A paid Apple Developer Program membership is **not required** for a developer to install and test an app on their own personal device through Xcode. Xcode can use a free **Personal Team**. The free provisioning profile is temporary: Apple documents a 7-day expiry and limits on registered App IDs/devices/apps. The app must be rebuilt/reinstalled when the profile expires. See [Apple's developer-account overview](https://developer.apple.com/help/account/basics/about-your-developer-account/).

## One-time Xcode setup

1. Open `apps/clinic_app/ios/Runner.xcworkspace` in Xcode.
2. Select the **Runner** target, then **Signing & Capabilities**.
3. Enable **Automatically manage signing**.
4. Select your **Personal Team** and keep the bundle identifier `com.dentalclinics.mr`.
5. Connect and unlock the iPhone 13. In iOS, enable **Developer Mode** under Settings > Privacy & Security if requested, then restart the device.
6. Confirm the device appears in Xcode and in `xcrun devicectl list devices`.

## Install and launch

From the repository root on the Mac:

```bash
export IOS_DEVICE_ID="YOUR_IPHONE_UDID"
export API_BASE_URL="https://your-test-api.example"
bash scripts/install-ios-iphone.sh
```

The helper verifies that the API URL is HTTPS, checks the connected physical device, prepares the native iOS scaffold and Keychain settings, resolves Flutter dependencies, then invokes `flutter run`. Xcode performs development signing with the selected Personal Team and Flutter installs the native app on the phone.

For a local backend, use a hostname/IP reachable from the phone with a valid, trusted HTTPS certificate. Do **not** set `127.0.0.1`: on the iPhone that address refers to the phone itself, not the Mac. The app intentionally rejects plain HTTP on non-loopback addresses.

## What a free Personal Team does and does not provide

- It supports local development installation on a personal device.
- Provisioning expires after 7 days, so periodic rebuild/reinstall is expected.
- It is not TestFlight distribution, App Store distribution, or a durable organization-wide signing identity.
- TestFlight/App Store release still requires the appropriate Apple Developer Program membership, App Store Connect access, signing certificate, and provisioning profile.

## If there is no Mac

A GitHub macOS job can build an **iOS Simulator** app, but a Simulator `.app` is not an installable iPhone package. A physical iPhone install requires a correctly signed device build and a trusted provisioning profile. With no Mac/Xcode environment and no configured Apple signing identity, this repository cannot truthfully claim that the app has been installed on the iPhone 13.

The current CI workflow has not yet completed its iOS job because GitHub has failed to allocate a hosted runner. Do not treat a skipped job, a simulator artifact, or a PWA as proof of native iPhone installation.

## Current product limitations

PR #47 is still a Draft engineering build. The Flutter client currently has an Arabic-first UI; full French translation and a complete French LTR pass remain open. Its PowerSync screen is explicitly a synthetic local-only lab: it has no remote connector and is not the clinical offline-sync implementation. The client must remain restricted to synthetic test records until those integrations, tenant isolation, encrypted local storage, and restore/security tests are completed.
