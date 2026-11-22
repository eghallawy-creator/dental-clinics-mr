#!/usr/bin/env python3
"""Fail-closed validation for staged Restic backup sources."""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import stat
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional


MANIFEST_NAME = ".dental-export-manifest.json"
COMPLETE_NAME = ".dental-export-complete"
MAX_MEDICAL_FILE_BYTES = 64 * 1024 * 1024
OBJECT_KEY_RE = re.compile(r"^medical-files/([0-9a-f]{32})$")
SHA256_RE = re.compile(r"^[0-9A-F]{64}$")
BUCKET_RE = re.compile(r"^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$")


def fail(message: str) -> None:
    raise ValueError(message)


def require_private(path: Path, *, directory: bool = False) -> None:
    if path.is_symlink():
        fail(f"Backup source contains a symlink: {path.name}")
    if directory:
        if not path.is_dir():
            fail(f"Expected a directory: {path.name}")
    elif not path.is_file():
        fail(f"Expected a regular file: {path.name}")
    mode = stat.S_IMODE(path.stat(follow_symlinks=False).st_mode)
    if mode & 0o077:
        fail(f"Backup source must be private (no group/other permissions): {path.name}")


def parse_utc(value: object, field: str) -> datetime:
    if not isinstance(value, str) or not value:
        fail(f"Manifest field {field} must be a UTC timestamp.")
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as error:
        raise ValueError(f"Manifest field {field} is not a valid ISO-8601 timestamp.") from error
    if parsed.tzinfo is None or parsed.utcoffset() != timezone.utc.utcoffset(parsed):
        fail(f"Manifest field {field} must include a UTC offset (Z).")
    return parsed.astimezone(timezone.utc)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def validate_root(source: str) -> Path:
    raw = Path(source)
    if raw.is_symlink():
        fail("Backup source directory cannot be a symlink.")
    if not raw.is_absolute():
        fail("Backup source directory must be an absolute path.")
    root = raw.resolve(strict=True)
    require_private(root, directory=True)
    return root


def validate_medical_export(root: Path, expected_bucket: Optional[str]) -> None:
    manifest_path = root / MANIFEST_NAME
    complete_path = root / COMPLETE_NAME
    objects_dir = root / "medical-files"

    require_private(manifest_path)
    require_private(complete_path)
    require_private(objects_dir, directory=True)

    allowed_root = {MANIFEST_NAME, COMPLETE_NAME, "medical-files"}
    unexpected_root = {entry.name for entry in root.iterdir()} - allowed_root
    if unexpected_root:
        fail("Medical export contains unexpected top-level entries.")

    manifest_bytes = manifest_path.read_bytes()
    expected_marker = hashlib.sha256(manifest_bytes).hexdigest()
    marker = complete_path.read_text(encoding="ascii").strip()
    if marker != expected_marker:
        fail("Medical export completion marker does not match the manifest SHA-256.")

    try:
        manifest = json.loads(manifest_bytes)
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError("Medical export manifest is not valid UTF-8 JSON.") from error
    if not isinstance(manifest, dict):
        fail("Medical export manifest root must be an object.")
    if manifest.get("schema_version") != 1 or manifest.get("status") != "complete":
        fail("Medical export manifest must declare schema_version=1 and status=complete.")
    if not isinstance(manifest.get("snapshot_id"), str) or not manifest["snapshot_id"].strip():
        fail("Medical export manifest must include a snapshot_id.")
    bucket = manifest.get("source_bucket")
    if not isinstance(bucket, str) or not BUCKET_RE.fullmatch(bucket) or ".." in bucket or ".-" in bucket or "-." in bucket or IP_ADDRESS_LIKE(bucket):
        fail("Medical export manifest must include a valid lower-case S3 source_bucket.")
    if not expected_bucket or bucket != expected_bucket:
        fail("Medical export source_bucket does not match DENTAL_MEDICAL_SOURCE_BUCKET.")
    if manifest.get("source_prefix") != "medical-files/":
        fail("Medical export source_prefix must be exactly medical-files/.")

    export_start = parse_utc(manifest.get("export_started_at_utc"), "export_started_at_utc")
    export_end = parse_utc(manifest.get("export_completed_at_utc"), "export_completed_at_utc")
    if export_end < export_start:
        fail("Medical export completion time precedes its start time.")

    verification = manifest.get("database_verification")
    if not isinstance(verification, dict):
        fail("Medical export must include database_verification metadata.")
    if not isinstance(verification.get("snapshot_id"), str) or not verification["snapshot_id"].strip():
        fail("database_verification.snapshot_id is required.")
    database_snapshot_at = parse_utc(
        verification.get("snapshot_time_utc"), "database_verification.snapshot_time_utc"
    )
    if database_snapshot_at > export_start:
        fail("Database metadata snapshot must not be newer than the medical object export start.")
    verified_at = parse_utc(verification.get("verified_at_utc"), "database_verification.verified_at_utc")
    if verified_at < export_start or verified_at > export_end:
        fail("Database verification timestamp must fall within the export window.")

    objects = manifest.get("objects")
    if not isinstance(objects, list):
        fail("Medical export manifest objects must be an array.")
    rows_checked = verification.get("rows_checked")
    rows_matched = verification.get("rows_matched")
    if type(rows_checked) is not int or type(rows_matched) is not int:
        fail("database_verification row counts must be integers.")
    if rows_checked != rows_matched or rows_matched != len(objects):
        fail("Database verification counts must equal the number of exported objects.")

    expected_files: set[str] = set()
    for item in objects:
        if not isinstance(item, dict):
            fail("Each medical export object must be a JSON object.")
        key = item.get("key")
        relative_path = item.get("path")
        match = OBJECT_KEY_RE.fullmatch(key) if isinstance(key, str) else None
        if not match or relative_path != key:
            fail("Medical export object keys/paths must match medical-files/{32 lowercase hex}.")
        filename = match.group(1)
        if filename in expected_files:
            fail("Medical export manifest contains a duplicate object key.")
        expected_files.add(filename)

        byte_length = item.get("byte_length")
        if type(byte_length) is not int or not 1 <= byte_length <= MAX_MEDICAL_FILE_BYTES:
            fail("Medical export byte_length is outside the permitted 1..64 MiB range.")
        sha256_hex = item.get("sha256_hex")
        if not isinstance(sha256_hex, str) or not SHA256_RE.fullmatch(sha256_hex):
            fail("Medical export sha256_hex must be 64 uppercase hexadecimal characters.")

        object_path = objects_dir / filename
        require_private(object_path)
        if object_path.stat().st_size != byte_length:
            fail("Medical export object byte length does not match its manifest.")
        if sha256_file(object_path) != sha256_hex:
            fail("Medical export object SHA-256 does not match its manifest.")

    actual_files: set[str] = set()
    for entry in objects_dir.iterdir():
        if entry.is_symlink():
            fail("Medical export object directory cannot contain symlinks.")
        if not entry.is_file():
            fail("Medical export object directory may contain only flat regular files.")
        actual_files.add(entry.name)
    if actual_files != expected_files:
        fail("Medical export object files do not exactly match the manifest.")

    print(f"PASS: verified completed medical export ({len(objects)} objects).")


def IP_ADDRESS_LIKE(value: str) -> bool:
    # Avoid accepting dotted-quad bucket names without importing another dependency.
    return bool(re.fullmatch(r"(?:[0-9]{1,3}\.){3}[0-9]{1,3}", value))


def validate_openbao_snapshot(root: Path) -> None:
    snapshot_path = root / "openbao-raft.snapshot"
    manifest_path = root / "manifest.txt"
    require_private(snapshot_path)
    require_private(manifest_path)
    if {entry.name for entry in root.iterdir()} != {"openbao-raft.snapshot", "manifest.txt"}:
        fail("OpenBao snapshot staging directory contains unexpected entries.")

    values: dict[str, str] = {}
    for line in manifest_path.read_text(encoding="utf-8").splitlines():
        if not line or "=" not in line:
            fail("OpenBao snapshot manifest contains an invalid line.")
        key, value = line.split("=", 1)
        if key in values or not value:
            fail("OpenBao snapshot manifest contains duplicate or empty fields.")
        values[key] = value
    required = {"snapshot_created_at_utc", "openbao_version", "snapshot_sha256", "snapshot_size_bytes"}
    if set(values) != required:
        fail("OpenBao snapshot manifest fields do not match the required schema.")
    parse_utc(values["snapshot_created_at_utc"], "snapshot_created_at_utc")
    if not re.fullmatch(r"[0-9a-f]{64}", values["snapshot_sha256"]):
        fail("OpenBao snapshot manifest SHA-256 is malformed.")
    if not values["openbao_version"].strip():
        fail("OpenBao snapshot manifest must include the OpenBao version.")
    try:
        expected_size = int(values["snapshot_size_bytes"])
    except ValueError as error:
        raise ValueError("OpenBao snapshot size must be an integer.") from error
    if expected_size < 1 or snapshot_path.stat().st_size != expected_size:
        fail("OpenBao snapshot byte length does not match its manifest.")
    if sha256_file(snapshot_path).lower() != values["snapshot_sha256"]:
        fail("OpenBao snapshot SHA-256 does not match its manifest.")
    print("PASS: verified OpenBao Raft snapshot staging.")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kind", choices=("medical-export", "openbao-snapshot"), required=True)
    parser.add_argument("--expected-bucket")
    parser.add_argument("source_dir")
    args = parser.parse_args()
    try:
        root = validate_root(args.source_dir)
        if args.kind == "medical-export":
            validate_medical_export(root, args.expected_bucket)
        else:
            validate_openbao_snapshot(root)
        return 0
    except (OSError, ValueError) as error:
        print(f"ERROR: Restic source validation failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
