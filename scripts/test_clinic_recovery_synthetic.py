#!/usr/bin/env python3
"""Isolated contract-negative tests for the synthetic clinic recovery drill."""
from __future__ import annotations

import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import drill_clinic_recovery_synthetic as recovery  # noqa: E402


class ClinicRecoveryContractTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="dental-recovery-contract-test-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.backup, self.target, self.objects = recovery.setup_fixture(self.root)

    def fingerprints(self) -> dict[str, str]:
        with sqlite3.connect(self.target) as db:
            return {clinic: recovery.tenant_fingerprint(db, clinic)
                    for clinic in (recovery.CLINIC_A, recovery.CLINIC_B)}

    def assert_rejected_without_write(self, reason: str) -> None:
        before = self.fingerprints()
        with self.assertRaisesRegex((ValueError, sqlite3.Error), reason):
            recovery.recover_one_clinic(
                self.backup, self.target, self.objects,
                self.root / "should-not-exist", recovery.CLINIC_A)
        self.assertEqual(self.fingerprints(), before)
        self.assertFalse((self.root / "should-not-exist").exists())

    def test_success_only_clinic_a_restored(self) -> None:
        original = self.fingerprints()
        result = recovery.recover_one_clinic(
            self.backup, self.target, self.objects, self.root / "out", recovery.CLINIC_A)
        self.assertTrue(result["clinic_restored"])
        self.assertTrue(result["unrelated_clinic_unchanged"])
        self.assertEqual(self.fingerprints()[recovery.CLINIC_B], original[recovery.CLINIC_B])
        self.assertNotEqual(self.fingerprints()[recovery.CLINIC_A], original[recovery.CLINIC_A])
        self.assertEqual((self.root / "out" / recovery.KEY_A).read_bytes(), recovery.SYNTHETIC_A)
        self.assertFalse((self.root / "out" / recovery.KEY_B).exists())

    def test_interruption_atomic_rollback(self) -> None:
        original = self.fingerprints()
        with self.assertRaisesRegex(RuntimeError, "Injected interruption"):
            recovery.recover_one_clinic(
                self.backup, self.target, self.objects, self.root / "interrupted",
                recovery.CLINIC_A, fail_after_delete=True)
        self.assertEqual(self.fingerprints(), original)
        self.assertFalse((self.root / "interrupted").exists())

    def test_object_sha256_tamper_rejected(self) -> None:
        (self.objects / recovery.KEY_A).write_bytes(b"tampered-but-still-synthetic")
        self.assert_rejected_without_write("size or SHA-256")

    def test_object_missing_rejected(self) -> None:
        (self.objects / recovery.KEY_A).unlink()
        self.assert_rejected_without_write("missing or symlinked")

    def test_symlinked_object_rejected(self) -> None:
        path = self.objects / recovery.KEY_A
        path.unlink()
        path.symlink_to(self.objects / recovery.KEY_B)
        self.assert_rejected_without_write("missing or symlinked")

    def test_cross_clinic_patient_fk_rejected(self) -> None:
        # Deliberately poison A's file record to reference B's patient: never copy it.
        with sqlite3.connect(self.backup) as db:
            db.execute("PRAGMA foreign_keys=OFF")
            db.execute("UPDATE medical_files SET patient_id=? WHERE id=?",
                       (recovery.PATIENT_B, recovery.FILE_A))
            db.commit()
        self.assert_rejected_without_write("outside the selected clinic")

    def test_invalid_tenant_rejected(self) -> None:
        before = self.fingerprints()
        with self.assertRaisesRegex(ValueError, "hard-coded synthetic clinic IDs"):
            recovery.recover_one_clinic(
                self.backup, self.target, self.objects, self.root / "invalid",
                "not-a-synthetic-clinic")
        self.assertEqual(self.fingerprints(), before)

    def test_report_is_not_a_production_rto_claim(self) -> None:
        evidence = recovery.run_drill()
        self.assertEqual(evidence["engine"], "sqlite3 disposable fixture (NOT PostgreSQL RLS/PITR)")
        self.assertIn("production RPO/RTO", evidence["not_certified"])
        self.assertIn("PostgreSQL row-level-security", evidence["not_certified"])
        self.assertTrue(evidence["checks"]["foreign_clinic_file_not_restored"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
