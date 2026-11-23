#!/usr/bin/env python3
"""Synthetic-only unit tests for the read-only release evidence validator."""
from datetime import datetime, timezone, timedelta
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from verify_release_evidence import REQUIRED_GATES, verify


class EvidenceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.file = self.root / "test-proof.txt"
        self.file.write_text("FAKE SYNTHETIC PROOF FOR UNIT TESTS", encoding="utf-8")
        self.manifest = self.root / "manifest.json"
        checksum = hashlib.sha256(self.file.read_bytes()).hexdigest()
        reviewed = (datetime.now(timezone.utc) - timedelta(minutes=1)).isoformat()
        self.data = {
            "environment": "synthetic-pilot", "patient_data_enabled": False,
            "release_sha": "a" * 40,
            "gates": {gate: {"status": "passed", "reviewer": "Synthetic Test Reviewer",
                    "reviewed_at": reviewed, "evidence_file": self.file.name,
                    "sha256": checksum} for gate in REQUIRED_GATES},
        }

    def check(self):
        self.manifest.write_text(json.dumps(self.data), encoding="utf-8")
        return verify(self.manifest, self.root)

    def test_structural_proof_passes_but_does_not_authorize_deployment(self):
        self.assertEqual([], self.check())

    def test_missing_gate_fails_closed(self):
        del self.data["gates"][REQUIRED_GATES[0]]
        self.assertIn("missing evidence record", " ".join(self.check()))

    def test_pending_gate_fails(self):
        self.data["gates"][REQUIRED_GATES[1]]["status"] = "pending"
        self.assertIn("not passed", " ".join(self.check()))

    def test_hash_tampering_fails(self):
        self.file.write_text("TAMPERED", encoding="utf-8")
        self.assertIn("checksum mismatch", " ".join(self.check()))

    def test_path_traversal_fails(self):
        self.data["gates"][REQUIRED_GATES[2]]["evidence_file"] = "../elsewhere"
        self.assertIn("inside artifact root", " ".join(self.check()))

    def test_symlink_fails(self):
        link = self.root / "evidence-link.txt"
        link.symlink_to(self.file)
        self.data["gates"][REQUIRED_GATES[3]]["evidence_file"] = link.name
        self.assertIn("symlink", " ".join(self.check()))

    def test_real_patient_data_always_blocked(self):
        self.data["patient_data_enabled"] = True
        self.assertIn("patient_data_enabled must be false", " ".join(self.check()))

    def test_future_review_fails(self):
        self.data["gates"][REQUIRED_GATES[4]]["reviewed_at"] = (datetime.now(timezone.utc) + timedelta(days=2)).isoformat()
        self.assertIn("invalid reviewed_at", " ".join(self.check()))

    def test_invalid_manifest_fails(self):
        self.manifest.write_text("not JSON", encoding="utf-8")
        self.assertIn("Cannot read valid manifest", " ".join(verify(self.manifest, self.root)))


if __name__ == "__main__":
    unittest.main()
