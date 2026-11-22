#!/usr/bin/env bash
set -euo pipefail

: "${IOS_DEVICE_ID:?Set IOS_DEVICE_ID to the UDID of one connected physical iPhone}"

command -v flutter >/dev/null || { echo "Flutter is required" >&2; exit 1; }
command -v xcrun >/dev/null || { echo "Xcode command-line tools are required" >&2; exit 1; }
command -v python3 >/dev/null || { echo "Python 3 is required" >&2; exit 1; }

PROJECT="apps/clinic_app/ios/Runner.xcodeproj/project.pbxproj"
if [[ ! -f "$PROJECT" ]]; then
  (
    cd apps/clinic_app
    flutter create --platforms=ios --org=com.dentalclinics --project-name=mr --no-pub .
  )
fi

DEVICE_LIST="$(xcrun devicectl list devices 2>&1)"
if ! grep -Fq "$IOS_DEVICE_ID" <<< "$DEVICE_LIST"; then
  echo "The requested physical iPhone is not present in xcrun devicectl list devices." >&2
  echo "Unlock the iPhone, accept Trust This Computer, and verify IOS_DEVICE_ID." >&2
  exit 1
fi

python3 scripts/configure_ios_keychain_entitlements.py
(
  cd apps/clinic_app
  flutter pub get
  flutter test integration_test/device_smoke_test.dart -d "$IOS_DEVICE_ID"
)

echo "Physical iPhone secure-storage integration test passed: $IOS_DEVICE_ID"
