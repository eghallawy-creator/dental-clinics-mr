#!/usr/bin/env python3
"""Configure iOS Keychain entitlements required by flutter_secure_storage."""
from pathlib import Path
import re

APP_ID = "com.dentalclinics.mr"
IOS_ROOT = Path("apps/clinic_app/ios")
PROJECT = IOS_ROOT / "Runner.xcodeproj" / "project.pbxproj"
RUNNER = IOS_ROOT / "Runner"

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
print(f"Configured Keychain entitlements for {APP_ID} in Debug, Profile and Release.")
