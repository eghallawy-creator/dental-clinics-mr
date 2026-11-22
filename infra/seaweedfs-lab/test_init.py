"""Synthetic-only lab static checks (no Docker/clinical data required)."""
import importlib.util
import os
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("seaweed_init", ROOT / "init.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class LabConfigTests(unittest.TestCase):
    def test_generation_is_random_and_exclusive(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            target = module.make_env("chrislusf/seaweedfs:4.54", folder)
            data = target.read_text(encoding="utf-8")
            self.assertIn("SEAWEEDFS_IMAGE=chrislusf/seaweedfs:4.54", data)
            self.assertNotIn("DENTAL_S3_SECRET_KEY=admin", data)
            self.assertEqual(data.count("DENTAL_S3_SECRET_KEY="), 1)
            self.assertEqual(data.count("DENTAL_S3_SSE_KEK="), 1)
            self.assertEqual(data.count("DENTAL_S3_SSE_KEK_PASSPHRASE="), 1)
            self.assertRegex(data, r"DENTAL_S3_SSE_KEK=[a-f0-9]{64}")
            with self.assertRaises(FileExistsError):
                module.make_env("chrislusf/seaweedfs:4.54", folder)
            if os.name == "posix":
                self.assertEqual(target.stat().st_mode & 0o777, 0o600)

    def test_refuses_unpinned_images(self):
        for name in ("chrislusf/seaweedfs:latest", "untrusted/storage:1.0", "chrislusf/seaweedfs:bad tag"):
            with self.subTest(name=name):
                with tempfile.TemporaryDirectory() as directory:
                    with self.assertRaises(ValueError):
                        module.make_env(name, Path(directory))

    def test_compose_only_publishes_s3_to_loopback(self):
        compose = (ROOT / "compose.yaml").read_text(encoding="utf-8")
        self.assertIn('127.0.0.1:8333:8333', compose)
        self.assertIn("- -admin.ui=false", compose)
        self.assertIn("- -master.telemetry=false", compose)
        self.assertIn("- -s3.encryptVolumeData=true", compose)
        self.assertIn("- -s3.iam.readOnly=true", compose)
        self.assertIn("WEED_S3_SSE_KEK_PASSPHRASE", compose)
        self.assertIn('127.0.0.1:3310:3310', compose)
        self.assertIn("CLAMD_CONF_StreamMaxLength: 80M", compose)
        self.assertIn("CLAMD_CONF_MaxFileSize: 80M", compose)
        self.assertIn("CLAMD_CONF_MaxScanSize: 128M", compose)
        self.assertIn("CLAMD_CONF_ReadTimeout: 180", compose)
        self.assertIn("CLAMD_CONF_ConcurrentDatabaseReload: 'no'", compose)

if __name__ == "__main__":
    unittest.main()
