#!/usr/bin/env bash
set -euo pipefail

: "${IOS_DEVICE_ID:?Set IOS_DEVICE_ID to the UDID of the connected iPhone 13}"
: "${API_BASE_URL:?Set API_BASE_URL to the HTTPS test API origin reachable by the iPhone}"

command -v flutter >/dev/null || { echo "Flutter is required" >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "Xcode is required; a simulator build cannot install on a physical iPhone" >&2; exit 1; }
command -v xcrun >/dev/null || { echo "Xcode command-line tools are required" >&2; exit 1; }
command -v python3 >/dev/null || { echo "Python 3 is required" >&2; exit 1; }

python3 - "$API_BASE_URL" <<'PY'
import ipaddress
import sys
from urllib.parse import urlsplit

url = urlsplit(sys.argv[1])
host = (url.hostname or "").rstrip(".").lower()
loopback = host == "localhost" or host.endswith(".localhost")
try:
    loopback = loopback or ipaddress.ip_address(host).is_loopback
except ValueError:
    pass

if (
    url.scheme != "https"
    or not host
    or loopback
    or url.username is not None
    or url.password is not None
    or url.query
    or url.fragment
):
    raise SystemExit(
        "API_BASE_URL must be a trusted, non-loopback HTTPS URL without credentials, query, or fragment. "
        "A physical iPhone cannot use 127.0.0.1 to reach the Mac."
    )
PY

DEVICE_LIST="$(xcrun devicectl list devices 2>&1)"
if ! grep -Fq "$IOS_DEVICE_ID" <<< "$DEVICE_LIST"; then
  echo "The requested iPhone is not present in xcrun devicectl list devices." >&2
  echo "Unlock it, connect by USB, accept Trust This Computer, and verify IOS_DEVICE_ID." >&2
  exit 1
fi

PROJECT="apps/clinic_app/ios/Runner.xcodeproj/project.pbxproj"
if [[ ! -f "$PROJECT" ]]; then
  (
    cd apps/clinic_app
    flutter create --platforms=ios --org=com.dentalclinics --project-name=mr --no-pub .
  )
fi

python3 scripts/configure_ios_keychain_entitlements.py
(
  cd apps/clinic_app
  flutter pub get
)

echo "Launching the native Flutter app on device $IOS_DEVICE_ID."
echo "Xcode must already be signed in with an Apple Account and Runner must use its Personal Team."
flutter run --debug -d "$IOS_DEVICE_ID" --dart-define="API_BASE_URL=$API_BASE_URL"
