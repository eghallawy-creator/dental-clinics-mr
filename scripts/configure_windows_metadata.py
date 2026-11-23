#!/usr/bin/env python3
"""Apply stable Windows product metadata to the generated Flutter runner."""

from pathlib import Path
import re
import sys

WINDOWS_ROOT = Path("apps/clinic_app/windows")
CMAKE = WINDOWS_ROOT / "CMakeLists.txt"
RESOURCE = WINDOWS_ROOT / "runner" / "Runner.rc"
MAIN_CPP = WINDOWS_ROOT / "runner" / "main.cpp"

PRODUCT_NAME = "Dental Clinics MR"
BINARY_NAME = "DentalClinicsMR"
COPYRIGHT = "Copyright (C) 2026 Dental Clinics MR. All rights reserved."


def replace_once(source: str, pattern: str, replacement: str, description: str) -> str:
    updated, count = re.subn(pattern, replacement, source, count=1, flags=re.MULTILINE)
    if count == 0:
        raise SystemExit(f"Could not configure Windows {description}; generated template changed.")
    return updated


for required in (CMAKE, RESOURCE, MAIN_CPP):
    if not required.is_file():
        raise SystemExit(f"Generated Windows runner file not found: {required}")

cmake = CMAKE.read_text(encoding="utf-8")
if f'set(BINARY_NAME "{BINARY_NAME}")' not in cmake:
    cmake = replace_once(
        cmake,
        r'(?m)^set\(BINARY_NAME "[^"]+"\)$',
        f'set(BINARY_NAME "{BINARY_NAME}")',
        "binary name",
    )
if f"project({BINARY_NAME} LANGUAGES CXX)" not in cmake:
    cmake = replace_once(
        cmake,
        r"(?m)^project\([A-Za-z0-9_.-]+ LANGUAGES CXX\)$",
        f"project({BINARY_NAME} LANGUAGES CXX)",
        "CMake project name",
    )
CMAKE.write_text(cmake, encoding="utf-8")

resource = RESOURCE.read_text(encoding="utf-8")
for key, value in (
    ("CompanyName", PRODUCT_NAME),
    ("FileDescription", PRODUCT_NAME),
    ("InternalName", BINARY_NAME),
    ("OriginalFilename", f"{BINARY_NAME}.exe"),
    ("ProductName", PRODUCT_NAME),
):
    pattern = rf'(^\s*VALUE "{re.escape(key)}",\s+")[^"]*(")'
    if f'VALUE "{key}", "{value}"' not in resource:
        resource = replace_once(
            resource,
            pattern,
            rf'\g<1>{value}\g<2>',
            f"resource metadata {key}",
        )

if COPYRIGHT not in resource:
    resource, count = re.subn(
        r'(^\s*VALUE "LegalCopyright",\s+")[^"]*(")',
        lambda match: match.group(1) + COPYRIGHT + match.group(2),
        resource,
        count=1,
        flags=re.MULTILINE,
    )
    if count == 0:
        raise SystemExit("Could not configure Windows LegalCopyright resource metadata.")
RESOURCE.write_text(resource, encoding="utf-8")

main_cpp = MAIN_CPP.read_text(encoding="utf-8")
if f'window.Create(L"{PRODUCT_NAME}"' not in main_cpp:
    main_cpp = replace_once(
        main_cpp,
        r'window\.Create\(L"[^"]+"',
        f'window.Create(L"{PRODUCT_NAME}"',
        "window title",
    )
MAIN_CPP.write_text(main_cpp, encoding="utf-8")

print(f"Configured Windows product metadata: {PRODUCT_NAME} ({BINARY_NAME}.exe).")
