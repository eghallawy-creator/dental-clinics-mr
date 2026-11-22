#!/usr/bin/env bash
set -euo pipefail

APK="apps/clinic_app/build/app/outputs/flutter-apk/app-debug.apk"
FLOW=".maestro/flows/clinic-app-smoke.yaml"

command -v adb >/dev/null || { echo "adb is required" >&2; exit 1; }
command -v maestro >/dev/null || { echo "Maestro is required" >&2; exit 1; }
command -v flutter >/dev/null || { echo "Flutter is required" >&2; exit 1; }
test -s "$APK" || { echo "APK not found: $APK" >&2; exit 1; }
test -s "$FLOW" || { echo "Maestro flow not found: $FLOW" >&2; exit 1; }

DEVICE="${ANDROID_SERIAL:-}"
if [[ -z "$DEVICE" ]]; then
  mapfile -t DEVICES < <(adb devices | awk '$2 == "device" {print $1}')
  if [[ "${#DEVICES[@]}" -ne 1 ]]; then
    echo "Connect exactly one authorized Android device or set ANDROID_SERIAL." >&2
    exit 1
  fi
  DEVICE="${DEVICES[0]}"
fi

[[ "$(adb -s "$DEVICE" get-state)" == "device" ]] || {
  echo "Android device is not authorized/ready: $DEVICE" >&2
  exit 1
}

IS_EMULATOR="$(adb -s "$DEVICE" shell getprop ro.kernel.qemu | tr -d '\r')"
[[ "$IS_EMULATOR" != "1" ]] || {
  echo "This script is for a physical Android device, not an emulator." >&2
  exit 1
}

# Allow a debug build using http://127.0.0.1:5000 to reach the developer API on the host.
adb -s "$DEVICE" reverse tcp:5000 tcp:5000
cleanup_reverse() {
  adb -s "$DEVICE" reverse --remove tcp:5000 >/dev/null 2>&1 || true
}
trap cleanup_reverse EXIT

adb -s "$DEVICE" install -r "$APK"
maestro --device "$DEVICE" test "$FLOW"
(
  cd apps/clinic_app
  flutter pub get
  flutter test integration_test/device_smoke_test.dart -d "$DEVICE"
)
echo "Physical Android Maestro and secure-storage integration tests passed: $DEVICE"
