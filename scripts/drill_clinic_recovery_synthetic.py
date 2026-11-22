#!/usr/bin/env python3
"""Disposable two-clinic recovery contract drill (SQLite, NOT PostgreSQL RLS).

No connection to an application or production database is accepted. Every byte used
by this fixture is generated inside a temporary directory. A successful run does NOT
certify PostgreSQL RLS, physical PITR, a remote S3 repository, or production RPO/RTO.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sqlite3
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

CLINIC_A = "11111111-1111-4111-8111-111111111111"
CLINIC_B = "22222222-2222-4222-8222-222222222222"
PATIENT_A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
PATIENT_B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
FILE_A = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
FILE_B = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
KEY_A = "medical-files/0123456789abcdef0123456789abcdef"
KEY_B = "medical-files/fedcba9876543210fedcba9876543210"
SYNTHETIC_A = b"synthetic-clinic-a-image-version-1\n"
SYNTHETIC_B = b"synthetic-clinic-b-document-version-1\n"

SCHEMA = """
PRAGMA foreign_keys=ON;
CREATE TABLE clinics (id TEXT PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE patients (
    clinic_id TEXT NOT NULL, id TEXT NOT NULL, note TEXT NOT NULL,
    PRIMARY KEY (clinic_id, id),
    FOREIGN KEY (clinic_id) REFERENCES clinics(id)
);
CREATE TABLE medical_files (
    clinic_id TEXT NOT NULL, id TEXT NOT NULL, patient_id TEXT NOT NULL,
    object_key TEXT NOT NULL UNIQUE, byte_length INTEGER NOT NULL,
    sha256_hex TEXT NOT NULL,
    PRIMARY KEY (clinic_id, id),
    FOREIGN KEY (clinic_id, patient_id) REFERENCES patients(clinic_id, id)
);
"""


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest().upper()


def snapshot_rows(db: sqlite3.Connection, clinic_id: str) -> dict[str, list[tuple]]:
    return {
        "patients": db.execute(
            "SELECT clinic_id,id,note FROM patients WHERE clinic_id=? ORDER BY id", (clinic_id,)
        ).fetchall(),
        "medical_files": db.execute(
            "SELECT clinic_id,id,patient_id,object_key,byte_length,sha256_hex "
            "FROM medical_files WHERE clinic_id=? ORDER BY id", (clinic_id,)
        ).fetchall(),
    }


def tenant_fingerprint(db: sqlite3.Connection, clinic_id: str) -> str:
    return digest(json.dumps(snapshot_rows(db, clinic_id), sort_keys=True).encode("utf-8"))


def setup_fixture(root: Path) -> tuple[Path, Path, Path]:
    """Create two independent synthetic databases and a snapshot object set."""
    snapshot_path = root / "disposable-backup.sqlite3"
    target_path = root / "disposable-recovery.sqlite3"
    object_root = root / "snapshot-objects"
    object_root.mkdir(mode=0o700)
    (object_root / "medical-files").mkdir(mode=0o700)
    for key, data in ((KEY_A, SYNTHETIC_A), (KEY_B, SYNTHETIC_B)):
        file = object_root / key
        file.write_bytes(data)
        file.chmod(0o600)

    for path in (snapshot_path, target_path):
        with sqlite3.connect(path) as db:
            db.executescript(SCHEMA)
            db.executemany("INSERT INTO clinics(id,name) VALUES (?,?)", [
                (CLINIC_A, "SYNTHETIC-A"), (CLINIC_B, "SYNTHETIC-B")
            ])
            db.executemany("INSERT INTO patients VALUES (?,?,?)", [
                (CLINIC_A, PATIENT_A, "snapshot-a" if path == snapshot_path else "later-a"),
                (CLINIC_B, PATIENT_B, "snapshot-b" if path == snapshot_path else "later-b"),
            ])
            db.executemany("INSERT INTO medical_files VALUES (?,?,?,?,?,?)", [
                (CLINIC_A, FILE_A, PATIENT_A, KEY_A, len(SYNTHETIC_A), digest(SYNTHETIC_A)),
                (CLINIC_B, FILE_B, PATIENT_B, KEY_B, len(SYNTHETIC_B), digest(SYNTHETIC_B)),
            ])
            db.commit()
    return snapshot_path, target_path, object_root


def recover_one_clinic(
    backup_path: Path,
    target_path: Path,
    object_root: Path,
    output_dir: Path,
    clinic_id: str,
    *,
    fail_after_delete: bool = False,
) -> dict[str, object]:
    """Perform a tenant-only restore inside disposable SQLite. Never a production API."""
    if clinic_id not in (CLINIC_A, CLINIC_B):
        raise ValueError("Only hard-coded synthetic clinic IDs are accepted")
    if output_dir.exists():
        raise ValueError("Recovery output must be a newly created directory")
    if object_root.is_symlink() or not object_root.is_dir():
        raise ValueError("Snapshot object root must be a regular directory")

    with sqlite3.connect(backup_path) as backup, sqlite3.connect(target_path) as target:
        target.execute("PRAGMA foreign_keys=ON")
        backup.execute("PRAGMA foreign_keys=ON")
        if target.execute("PRAGMA foreign_key_check").fetchall():
            raise ValueError("Target foreign keys are invalid")
        patients = snapshot_rows(backup, clinic_id)["patients"]
        files = snapshot_rows(backup, clinic_id)["medical_files"]
        if not patients or not files:
            raise ValueError("Clinic snapshot has no synthetic patient/medical files")
        if not target.execute("SELECT 1 FROM clinics WHERE id=?", (clinic_id,)).fetchone():
            raise ValueError("Target is missing the selected clinic")
        all_keys = backup.execute("SELECT clinic_id,object_key FROM medical_files").fetchall()
        if len({key for _, key in all_keys}) != len(all_keys):
            raise ValueError("Medical object keys must be unique across clinics")
        if any(row[0] != clinic_id for row in patients + files):
            raise ValueError("Cross-clinic row in selected tenant snapshot")
        staged: dict[str, bytes] = {}
        for row in files:
            _, file_id, patient_id, key, size, expected_sha = row
            if key not in (KEY_A, KEY_B) or not key.startswith("medical-files/"):
                raise ValueError("Invalid synthetic medical file key")
            if (clinic_id, patient_id) not in {(p[0], p[1]) for p in patients}:
                raise ValueError("Medical file references a patient outside the selected clinic")
            candidate = object_root / key
            if candidate.is_symlink() or not candidate.is_file():
                raise ValueError("Expected medical object missing or symlinked")
            payload = candidate.read_bytes()
            if not payload or len(payload) != size or digest(payload) != expected_sha:
                raise ValueError("Medical object size or SHA-256 mismatch")
            staged[key] = payload
        if len(staged) != len(files):
            raise ValueError("Duplicate object keys found")
        unrelated_before = tenant_fingerprint(target, CLINIC_B if clinic_id == CLINIC_A else CLINIC_A)
        target_before = tenant_fingerprint(target, clinic_id)
        started = time.perf_counter()
        target.execute("BEGIN IMMEDIATE")
        try:
            target.execute("DELETE FROM medical_files WHERE clinic_id=?", (clinic_id,))
            target.execute("DELETE FROM patients WHERE clinic_id=?", (clinic_id,))
            if fail_after_delete:
                raise RuntimeError("Injected interruption before recovery commit")
            target.executemany("INSERT INTO patients VALUES (?,?,?)", patients)
            target.executemany("INSERT INTO medical_files VALUES (?,?,?,?,?,?)", files)
            if target.execute("PRAGMA foreign_key_check").fetchall():
                raise ValueError("Foreign keys invalid after recovery")
            if snapshot_rows(target, clinic_id) != snapshot_rows(backup, clinic_id):
                raise ValueError("Selected clinic does not match backup")
            if tenant_fingerprint(target, CLINIC_B if clinic_id == CLINIC_A else CLINIC_A) != unrelated_before:
                raise ValueError("Unrelated clinic changed during recovery")
            # Outputs are a distinct, isolated folder. No overwrite of any live S3 object.
            output_dir.mkdir(mode=0o700)
            (output_dir / "medical-files").mkdir(mode=0o700)
            for key, payload in staged.items():
                dest = output_dir / key
                dest.write_bytes(payload)
                dest.chmod(0o600)
                if digest(dest.read_bytes()) != digest(payload):
                    raise ValueError("Restored object hash mismatch")
            target.commit()
        except Exception:
            target.rollback()
            # Tests run entirely in a disposable temporary directory.
            if output_dir.exists():
                for file in (output_dir / "medical-files").glob("*"):
                    file.unlink()
                (output_dir / "medical-files").rmdir()
                output_dir.rmdir()
            raise
        unrelated_after = tenant_fingerprint(target, CLINIC_B if clinic_id == CLINIC_A else CLINIC_A)
        if unrelated_after != unrelated_before:
            raise ValueError("Unrelated clinic changed")
        return {
            "clinic_restored": True,
            "selected_clinic_changed": target_before != tenant_fingerprint(target, clinic_id),
            "unrelated_clinic_unchanged": unrelated_before == unrelated_after,
            "selected_patient_rows": len(patients),
            "selected_medical_file_rows": len(files),
            "restored_file_hashes_matched": len(staged),
            "isolated_restore_seconds": round(time.perf_counter() - started, 6),
        }


def run_drill() -> dict[str, object]:
    with tempfile.TemporaryDirectory(prefix="dental-clinic-recovery-synthetic-") as temp:
        root = Path(temp)
        backup_path, target_path, objects = setup_fixture(root)
        with sqlite3.connect(target_path) as target:
            full_before = {id: tenant_fingerprint(target, id) for id in (CLINIC_A, CLINIC_B)}
        try:
            recover_one_clinic(backup_path, target_path, objects, root / "failed", CLINIC_A,
                               fail_after_delete=True)
            raise AssertionError("Injected failure was not rejected")
        except RuntimeError as error:
            if "Injected interruption" not in str(error):
                raise
        with sqlite3.connect(target_path) as target:
            if {id: tenant_fingerprint(target, id) for id in (CLINIC_A, CLINIC_B)} != full_before:
                raise AssertionError("Interrupted recovery failed to roll back")
        check = recover_one_clinic(backup_path, target_path, objects, root / "restored", CLINIC_A)
        with sqlite3.connect(target_path) as target, sqlite3.connect(backup_path) as backup:
            if snapshot_rows(target, CLINIC_A) != snapshot_rows(backup, CLINIC_A):
                raise AssertionError("Clinic A mismatch")
            if tenant_fingerprint(target, CLINIC_B) != full_before[CLINIC_B]:
                raise AssertionError("Clinic B was changed")
            if [row[0] for row in target.execute(
                "SELECT clinic_id FROM medical_files WHERE clinic_id=?", (CLINIC_A,)
            ).fetchall()] != [CLINIC_A]:
                raise AssertionError("Scoped lookup returned another clinic")
        if sorted(str(p.relative_to(root / "restored")) for p in (root / "restored").rglob("*")
                  if p.is_file()) != [KEY_A]:
            raise AssertionError("Exported files crossed clinic boundary")
    return {
        "schema_version": 1,
        "status": "passed",
        "drill": "two-clinic-isolated-sqlite-recovery-contract",
        "generated_at_utc": datetime.now(timezone.utc).isoformat(),
        "synthetic_only": True,
        "engine": "sqlite3 disposable fixture (NOT PostgreSQL RLS/PITR)",
        "checks": {**check, "interrupted_transaction_rolled_back": True,
                   "foreign_clinic_file_not_restored": True,
                   "clinic_scoped_query_only": True},
        "not_certified": ["PostgreSQL row-level-security", "PITR", "full-host recovery",
                          "S3 offsite recovery", "OpenBao key recovery", "production RPO/RTO"],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, help="New JSON report path; never overwrites")
    args = parser.parse_args()
    if os.environ.get("DENTAL_CLINIC_RECOVERY_DRILL_CONFIRM") != "SYNTHETIC_ONLY":
        print("ERROR: set DENTAL_CLINIC_RECOVERY_DRILL_CONFIRM=SYNTHETIC_ONLY", file=sys.stderr)
        return 2
    try:
        report = run_drill()
        if args.report:
            with args.report.open("x", encoding="utf-8") as stream:
                json.dump(report, stream, indent=2, sort_keys=True)
                stream.write("\n")
        print("PASS: disposable two-clinic recovery and interruption rollback; no production access")
        return 0
    except (OSError, ValueError, AssertionError, sqlite3.Error, RuntimeError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
