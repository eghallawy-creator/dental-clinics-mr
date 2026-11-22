#!/usr/bin/env python3
"""Configure iOS Keychain entitlements required by flutter_secure_storage."""
from pathlib import Path
import re

APP_ID = "com.dentalclinics.mr"
IOS_ROOT = Path("apps/clinic_app/ios")
PROJECT = IOS_ROOT / "Runner.xcodeproj" / "project.pbxproj"
RUNNER = IOS_ROOT / "Runner"
INFO_PLIST = RUNNER / "Info.plist"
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
print(f"Configured Keychain entitlements and display name for {APP_ID}.")
