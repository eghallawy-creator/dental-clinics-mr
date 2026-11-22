#!/usr/bin/env python3
"""Apply safe QA defaults to the generated Android application manifest."""
from pathlib import Path
import re

MANIFEST = Path("apps/clinic_app/android/app/src/main/AndroidManifest.xml")
APP_LABEL = "عيادات الأسنان MR"

if not MANIFEST.is_file():
    raise SystemExit(f"Generated Android manifest not found: {MANIFEST}")

source = MANIFEST.read_text(encoding="utf-8")
match = re.search(r"<application\\b[^>]*>", source, re.DOTALL)
if not match:
    raise SystemExit("AndroidManifest.xml does not contain an application element")

tag = match.group(0)

def set_attribute(tag: str, name: str, value: str) -> str:
    pattern = re.compile(rf'\\b{re.escape(name)}="[^"]*"')
    replacement = f'{name}="{value}"'
    if pattern.search(tag):
        return pattern.sub(replacement, tag, count=1)
    return tag[:-1].rstrip() + f' {replacement}>'

tag = set_attribute(tag, "android:label", APP_LABEL)
tag = set_attribute(tag, "android:allowBackup", "false")
updated = source[:match.start()] + tag + source[match.end():]
MANIFEST.write_text(updated, encoding="utf-8")
print("Set Android app label and disabled OS backup for secure-storage safety.")
