#!/usr/bin/env python3
"""Apply safe Android QA defaults and the current Google Play target API."""

from pathlib import Path
import re

MANIFEST = Path("apps/clinic_app/android/app/src/main/AndroidManifest.xml")
APP_GRADLE_KTS = Path("apps/clinic_app/android/app/build.gradle.kts")
APP_GRADLE_GROOVY = Path("apps/clinic_app/android/app/build.gradle")
APP_LABEL = "عيادات الأسنان MR"
TARGET_API_LEVEL = 36


def set_attribute(tag: str, name: str, value: str) -> str:
    pattern = re.compile(rf'\\b{re.escape(name)}="[^"]*"')
    replacement = f'{name}="{value}"'
    if pattern.search(tag):
        return pattern.sub(replacement, tag, count=1)
    return tag[:-1].rstrip() + f' {replacement}>'


if not MANIFEST.is_file():
    raise SystemExit(f"Generated Android manifest not found: {MANIFEST}")

source = MANIFEST.read_text(encoding="utf-8")
match = re.search(r"<application\\b[^>]*>", source, re.DOTALL)
if not match:
    raise SystemExit("AndroidManifest.xml does not contain an application element")

tag = set_attribute(match.group(0), "android:label", APP_LABEL)
tag = set_attribute(tag, "android:allowBackup", "false")
updated_manifest = source[:match.start()] + tag + source[match.end():]
MANIFEST.write_text(updated_manifest, encoding="utf-8")

gradle_file = APP_GRADLE_KTS if APP_GRADLE_KTS.is_file() else APP_GRADLE_GROOVY
if not gradle_file.is_file():
    raise SystemExit(
        "Generated Android app Gradle file not found; expected build.gradle.kts or build.gradle."
    )

gradle = gradle_file.read_text(encoding="utf-8")
if gradle_file == APP_GRADLE_KTS:
    gradle, compile_count = re.subn(
        r"\\bcompileSdk\\s*=\\s*flutter\\.compileSdkVersion\\b",
        "compileSdk = maxOf(flutter.compileSdkVersion, 36)",
        gradle,
        count=1,
    )
    if compile_count == 0 and not re.search(
        r"\\bcompileSdk\\s*=\\s*(?:maxOf\\(flutter\\.compileSdkVersion,\\s*36\\)|36)\\b",
        gradle,
    ):
        raise SystemExit("Could not set Android compileSdk to at least API 36.")

    gradle, target_count = re.subn(
        r"\\btargetSdk\\s*=\\s*flutter\\.targetSdkVersion\\b",
        "targetSdk = 36",
        gradle,
        count=1,
    )
    if target_count == 0 and not re.search(r"\\btargetSdk\\s*=\\s*36\\b", gradle):
        raise SystemExit("Could not set Android targetSdk to API 36.")
else:
    gradle, compile_count = re.subn(
        r"\\bcompileSdkVersion\\s+flutter\\.compileSdkVersion\\b",
        "compileSdkVersion 36",
        gradle,
        count=1,
    )
    if compile_count == 0 and not re.search(r"\\bcompileSdkVersion\\s+36\\b", gradle):
        raise SystemExit("Could not set Android compileSdkVersion to API 36.")

    gradle, target_count = re.subn(
        r"\\btargetSdkVersion\\s+flutter\\.targetSdkVersion\\b",
        "targetSdkVersion 36",
        gradle,
        count=1,
    )
    if target_count == 0 and not re.search(r"\\btargetSdkVersion\\s+36\\b", gradle):
        raise SystemExit("Could not set Android targetSdkVersion to API 36.")

gradle_file.write_text(gradle, encoding="utf-8")
print(
    f"Configured Android label, disabled OS backup, and set compile/target SDK to API {TARGET_API_LEVEL}."
)
