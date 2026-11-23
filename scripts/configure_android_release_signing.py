#!/usr/bin/env python3
"""Configure Android release signing from ephemeral CI environment secrets.

The keystore is written only to ANDROID_KEYSTORE_PATH (outside the repository).
The generated key.properties file is ignored by Git and must be deleted after
the release build. Never pass production signing material as command-line args.
"""

from pathlib import Path
import base64
import os
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
ANDROID_ROOT = Path(
    os.environ.get("ANDROID_PROJECT_ROOT", str(ROOT / "apps/clinic_app/android"))
).resolve()
KTS = ANDROID_ROOT / "app" / "build.gradle.kts"
GROOVY = ANDROID_ROOT / "app" / "build.gradle"
KEY_PROPERTIES = ANDROID_ROOT / "key.properties"


def required_env(name: str) -> str:
    value = os.environ.get(name, "")
    if not value:
        raise SystemExit(f"Missing required release secret: {name}")
    return value


def escape_property(value: str) -> str:
    return (
        value.replace("\\", "\\\\")
        .replace("\r", "\\r")
        .replace("\n", "\\n")
        .replace("\t", "\\t")
        .replace(":", "\\:")
        .replace("=", "\\=")
        .replace("#", "\\#")
        .replace("!", "\\!")
        .replace(" ", "\\ ")
    )


def configure_kotlin_gradle(path: Path) -> None:
    source = path.read_text(encoding="utf-8")

    if "import java.util.Properties" not in source:
        if not source.startswith("plugins {"):
            raise SystemExit("Unexpected build.gradle.kts template: plugins block not at file start.")
        source = "import java.io.FileInputStream\nimport java.util.Properties\n\n" + source

    if "val keystoreProperties = Properties()" not in source:
        marker = "\nandroid {"
        if marker not in source:
            raise SystemExit("Could not locate android block in build.gradle.kts.")
        properties_block = """
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {"""
        source = source.replace(marker, "\n" + properties_block, 1)

    if 'create("release")' not in source:
        marker = "\n    buildTypes {"
        if marker not in source:
            raise SystemExit("Could not locate buildTypes block in build.gradle.kts.")
        signing_block = """
    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }

    buildTypes {"""
        source = source.replace(marker, "\n" + signing_block, 1)

    source, replaced = re.subn(
        r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
        'signingConfig = signingConfigs.getByName("release")',
        source,
        count=1,
    )
    if replaced == 0 and 'signingConfig = signingConfigs.getByName("release")' not in source:
        raise SystemExit("Could not attach release signing configuration to the release build type.")

    path.write_text(source, encoding="utf-8")


def configure_groovy_gradle(path: Path) -> None:
    source = path.read_text(encoding="utf-8")

    if "import java.util.Properties" not in source:
        if not source.startswith("plugins {"):
            raise SystemExit("Unexpected build.gradle template: plugins block not at file start.")
        source = "import java.io.FileInputStream\nimport java.util.Properties\n\n" + source

    if "def keystoreProperties = new Properties()" not in source:
        marker = "\nandroid {"
        if marker not in source:
            raise SystemExit("Could not locate android block in build.gradle.")
        properties_block = """
def keystoreProperties = new Properties()
def keystorePropertiesFile = rootProject.file('key.properties')
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(new FileInputStream(keystorePropertiesFile))
}

android {"""
        source = source.replace(marker, "\n" + properties_block, 1)

    if "release {" not in source or "signingConfigs {" not in source:
        marker = "\n    buildTypes {"
        if marker not in source:
            raise SystemExit("Could not locate buildTypes block in build.gradle.")
        signing_block = """
    signingConfigs {
        release {
            keyAlias = keystoreProperties['keyAlias']
            keyPassword = keystoreProperties['keyPassword']
            storeFile = keystoreProperties['storeFile'] ? file(keystoreProperties['storeFile']) : null
            storePassword = keystoreProperties['storePassword']
        }
    }

    buildTypes {"""
        source = source.replace(marker, "\n" + signing_block, 1)

    source, replaced = re.subn(
        r"signingConfig\s*=\s*signingConfigs\.debug",
        "signingConfig = signingConfigs.release",
        source,
        count=1,
    )
    if replaced == 0:
        source, replaced = re.subn(
            r"signingConfig\s+signingConfigs\.debug",
            "signingConfig signingConfigs.release",
            source,
            count=1,
        )
    if replaced == 0 and not re.search(r"signingConfig\s*=?\s*signingConfigs\.release", source):
        raise SystemExit("Could not attach release signing configuration to the release build type.")

    path.write_text(source, encoding="utf-8")


def main() -> int:
    encoded = required_env("ANDROID_KEYSTORE_BASE64")
    store_password = required_env("ANDROID_STORE_PASSWORD")
    key_password = required_env("ANDROID_KEY_PASSWORD")
    key_alias = required_env("ANDROID_KEY_ALIAS")
    keystore_path_value = required_env("ANDROID_KEYSTORE_PATH")

    keystore_path = Path(keystore_path_value).expanduser().resolve()
    try:
        keystore_path.relative_to(ROOT)
    except ValueError:
        pass
    else:
        raise SystemExit("ANDROID_KEYSTORE_PATH must be outside the repository workspace.")

    try:
        keystore_bytes = base64.b64decode(encoded, validate=True)
    except Exception as exc:
        raise SystemExit("ANDROID_KEYSTORE_BASE64 is not valid unwrapped Base64.") from exc
    if len(keystore_bytes) < 128:
        raise SystemExit("Decoded Android keystore is unexpectedly small; refusing to continue.")

    if KTS.is_file():
        configure_kotlin_gradle(KTS)
    elif GROOVY.is_file():
        configure_groovy_gradle(GROOVY)
    else:
        raise SystemExit("Android app Gradle file not found; generate the Android scaffold first.")

    ANDROID_ROOT.mkdir(parents=True, exist_ok=True)
    keystore_path.parent.mkdir(parents=True, exist_ok=True)
    keystore_path.write_bytes(keystore_bytes)
    try:
        keystore_path.chmod(0o600)
    except OSError:
        pass

    properties = {
        "storePassword": store_password,
        "keyPassword": key_password,
        "keyAlias": key_alias,
        "storeFile": str(keystore_path),
    }
    KEY_PROPERTIES.write_text(
        "".join(f"{key}={escape_property(value)}\n" for key, value in properties.items()),
        encoding="utf-8",
    )
    try:
        KEY_PROPERTIES.chmod(0o600)
    except OSError:
        pass

    print("Android release signing configured from ephemeral secrets; key material is not tracked.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
