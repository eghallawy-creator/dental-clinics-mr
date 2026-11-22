#!/usr/bin/env python3
"""Configure iOS Keychain entitlements required by flutter_secure_storage."""
from pathlib import Path
import re

APP_ID = "com.dentalclinics.mr"
IOS_ROOT = Path("apps/clinic_app/ios")
PROJECT = IOS_ROOT / "Runner.xcodeproj" / "project.pbxproj"
RUNNER = IOS_ROOT / "Runner"
INFO_PLIST = RUNNER / "Info.plist"
PODFILE = IOS_ROOT / "Podfile"
APP_DISPLAY_NAME = "عيادات الأسنان MR"

ENTITLEMENTS = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>keychain-access-groups</key>
  <array/>
</dict>
</plist>
"""

if not PROJECT.is_file():
    raise SystemExit(f"Generated iOS Xcode project not found: {PROJECT}")

RUNNER.mkdir(parents=True, exist_ok=True)
(RUNNER / "DebugProfile.entitlements").write_text(ENTITLEMENTS, encoding="utf-8")
(RUNNER / "Release.entitlements").write_text(ENTITLEMENTS, encoding="utf-8")

source = PROJECT.read_text(encoding="utf-8")
pattern = re.compile(
    r"(buildSettings = \{\n)(.*?)(\n\t\t\t\};\n\t\t\tname = (Debug|Release|Profile);)",
    re.DOTALL,
)
patched = 0

def patch_config(match: re.Match[str]) -> str:
    global patched
    body = match.group(2)
    config = match.group(4)
    if f"PRODUCT_BUNDLE_IDENTIFIER = {APP_ID};" not in body:
        return match.group(0)

    entitlement_path = (
        "Runner/Release.entitlements" if config == "Release"
        else "Runner/DebugProfile.entitlements"
    )
    line = f"\n\t\t\t\tCODE_SIGN_ENTITLEMENTS = {entitlement_path};"
    if "CODE_SIGN_ENTITLEMENTS =" in body:
        if entitlement_path not in body:
            raise SystemExit(f"Unexpected existing CODE_SIGN_ENTITLEMENTS in {config} configuration")
    else:
        body += line
    patched += 1
    return match.group(1) + body + match.group(3)

updated = pattern.sub(patch_config, source)
if patched != 3:
    raise SystemExit(
        f"Expected to configure Debug, Release and Profile Runner targets for {APP_ID}; patched {patched}."
    )
deployment_pattern = re.compile(r"IPHONEOS_DEPLOYMENT_TARGET = ([0-9]+(?:\\.[0-9]+)*);")
deployment_values = deployment_pattern.findall(updated)
if not deployment_values:
    raise SystemExit("Generated Xcode project has no IPHONEOS_DEPLOYMENT_TARGET setting.")

def version_tuple(value: str) -> tuple[int, ...]:
    return tuple(int(part) for part in value.split("."))

updated = deployment_pattern.sub(
    lambda match: "IPHONEOS_DEPLOYMENT_TARGET = 13.0;"
    if version_tuple(match.group(1)) < (13, 0)
    else match.group(0),
    updated,
)
if not PODFILE.is_file():
    raise SystemExit(f"Generated CocoaPods Podfile not found: {PODFILE}")
podfile = PODFILE.read_text(encoding="utf-8")
pod_platform = re.search(r"platform :ios, ['\\\"]([0-9]+(?:\\.[0-9]+)*)['\\\"]", podfile)
if not pod_platform:
    raise SystemExit("Could not find the iOS platform declaration in Podfile.")
if version_tuple(pod_platform.group(1)) < (13, 0):
    podfile = podfile[:pod_platform.start()] + "platform :ios, '13.0'" + podfile[pod_platform.end():]
PODFILE.write_text(podfile, encoding="utf-8")
PROJECT.write_text(updated, encoding="utf-8")

if not INFO_PLIST.is_file():
    raise SystemExit(f"Generated iOS Info.plist not found: {INFO_PLIST}")
info = INFO_PLIST.read_text(encoding="utf-8")
display_name_pattern = re.compile(r"(<key>CFBundleDisplayName</key>\s*<string>).*?(</string>)", re.DOTALL)
info, display_name_count = display_name_pattern.subn(
    lambda match: match.group(1) + APP_DISPLAY_NAME + match.group(2), info, count=1
)
if display_name_count != 1:
    raise SystemExit("Could not set CFBundleDisplayName in generated iOS Info.plist")
INFO_PLIST.write_text(info, encoding="utf-8")
print(f"Configured iOS 13+ deployment target, Keychain entitlements and display name for {APP_ID}.")
