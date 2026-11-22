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
            self.assertIn("OPENBAO_IMAGE=ghcr.io/openbao/openbao:2.7.2", data)
            self.assertIn("RESTIC_IMAGE=restic/restic:0.20.0", data)
            self.assertIn("DENTAL_KMS_KEY_ID=dental-medical-files", data)
            self.assertRegex(data, r"OPENBAO_ROOT_TOKEN=[a-f0-9]{64}")
            self.assertRegex(data, r"DENTAL_S3_ACCESS_KEY=[a-f0-9]{24}")
            self.assertEqual(data.count("DENTAL_S3_SECRET_KEY="), 1)
            self.assertNotIn("DENTAL_S3_SSE_KEK", data)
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

    def test_compose_uses_private_openbao_and_kms_configuration(self):
        compose = (ROOT / "compose.yaml").read_text(encoding="utf-8")
        self.assertIn('127.0.0.1:8333:8333', compose)
        self.assertIn('127.0.0.1:8200:8200', compose)
        self.assertIn("- -admin.ui=false", compose)
        self.assertIn("- -master.telemetry=false", compose)
        self.assertIn("- -s3.config=/etc/seaweedfs/s3.json", compose)
        self.assertIn("- -s3.iam.readOnly=true", compose)
        self.assertIn("openbao-init:", compose)
        self.assertIn("service_completed_successfully", compose)
        self.assertNotIn("WEED_S3_SSE_KEK", compose)
        self.assertNotIn("- -s3.encryptVolumeData=true", compose)
        self.assertIn('127.0.0.1:3310:3310', compose)
        self.assertIn("CLAMD_CONF_StreamMaxLength: 80M", compose)
        self.assertIn("CLAMD_CONF_MaxFileSize: 80M", compose)
        self.assertIn("CLAMD_CONF_MaxScanSize: 128M", compose)
        self.assertIn("CLAMD_CONF_ReadTimeout: 180", compose)
        self.assertIn("CLAMD_CONF_ConcurrentDatabaseReload: 'no'", compose)

    def test_restore_drill_is_explicitly_synthetic_and_volume_scoped(self):
        restore = (ROOT / "restore_smoke.sh").read_text(encoding="utf-8")
        self.assertIn("DENTAL_SEAWEEDFS_RESTORE_CONFIRM", restore)
        self.assertIn("SYNTHETIC_ONLY", restore)
        self.assertIn('com.docker.compose.project', restore)
        self.assertIn('com.docker.compose.volume', restore)
        self.assertIn('VOLUME_NAME="dental-seaweedfs-data"', restore)
        self.assertIn('SEAWEEDFS_DATA_VOLUME:-$VOLUME_NAME', restore)
        self.assertIn('dental-seaweedfs-data', restore)
        self.assertIn('keep the synthetic Restic snapshot', restore)
        self.assertIn('if [[ "$status" -eq 0 || ! -f "$RESTORE_DIR/config" ]]', restore)
        self.assertIn('FIXTURE_DIR="$(mktemp -d)"', restore)
        self.assertIn('RESTORE_FIXTURE_MANIFEST="$FIXTURE_DIR/fixture.json"', restore)
        self.assertIn('RESTIC_PASSWORD_FILE=', restore)
        self.assertIn('password file (mode 0600)', restore)

    def test_medical_upload_routes_are_rate_limited_per_clinic_and_actor(self):
        program = (ROOT.parent.parent / "backend" / "Dental.Api" / "Program.cs").read_text(encoding="utf-8")
        direct = (ROOT.parent.parent / "backend" / "Dental.Api" / "MedicalFileEndpoints.cs").read_text(encoding="utf-8")
        tus = (ROOT.parent.parent / "backend" / "Dental.Api" / "MedicalTusUploadEndpoints.cs").read_text(encoding="utf-8")
        self.assertIn('o.AddPolicy("medical_upload"', program)
        self.assertIn('o.AddPolicy("medical_direct_upload"', program)
        self.assertIn('ctx.User.FindFirst("clinic_id")', program)
        self.assertIn('ctx.User.FindFirst("sub")', program)
        self.assertIn('PermitLimit=180', program)
        self.assertIn('PermitLimit=10', program)
        self.assertIn('.RequireRateLimiting("medical_direct_upload")', direct)
        self.assertIn('.RequireRateLimiting("medical_upload")', tus)
        self.assertLess(program.index("app.UseAuthentication();"), program.index("app.UseRateLimiter();"))
        self.assertLess(program.index("app.UseRateLimiter();"), program.index("app.UseAuthorization();"))

    def test_api_workflow_keeps_openbao_root_token_out_of_api_environment(self):
        workflow = (ROOT.parent.parent / ".github" / "workflows" / "api-smoke.yml").read_text(encoding="utf-8")
        self.assertNotIn('cat infra/seaweedfs-lab/.env >> "$GITHUB_ENV"', workflow)
        self.assertNotIn('echo "OPENBAO_ROOT_TOKEN=', workflow)
        self.assertIn('Only the API\'s scoped S3 identity', workflow)
        self.assertIn('zPING\\0', workflow)

    def test_seaweedfs_receives_approle_not_openbao_root_token(self):
        init = (ROOT / "init_openbao.py").read_text(encoding="utf-8")
        compose = (ROOT / "compose.yaml").read_text(encoding="utf-8")
        self.assertIn('"role_id": role_id', init)
        self.assertIn('"secret_id": secret_id', init)
        self.assertIn('capabilities = ["update"]', init)
        self.assertNotIn('"token":', init)
        self.assertIn('"allow_plaintext_backup": True', init)
        smoke = (ROOT / "smoke_s3.py").read_text(encoding="utf-8")
        self.assertIn('transit/backup/', smoke)
        self.assertIn('transit/restore/', smoke)
        production_readme = (ROOT / "production" / "README.md").read_text(encoding="utf-8")
        self.assertIn("Do not enable Transit", production_readme)
        seaweed_service = compose.split("  seaweedfs:", 1)[1].split("  clamav:", 1)[0]
        self.assertNotIn("OPENBAO_ROOT_TOKEN", seaweed_service)


if __name__ == "__main__":
    unittest.main()
