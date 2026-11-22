"""Offline, synthetic-only tests for Actions runner-allocation diagnostics."""

import importlib.util
import pathlib
import unittest
from unittest.mock import patch

SOURCE = pathlib.Path(__file__).resolve().parents[1] / "scripts" / "diagnose_runner_allocation.py"
SPEC = importlib.util.spec_from_file_location("runner_diagnostic", SOURCE)
module = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(module)


class RunnerDiagnosticTests(unittest.TestCase):
    def test_detect_failure_before_runner_assignment(self):
        job = {"status": "completed", "conclusion": "failure", "runner_id": 0,
               "runner_name": "", "steps": []}
        self.assertTrue(module.classify_job(job).startswith("pre-runner failure"))

    def test_real_test_failure_not_treated_as_runner_failure(self):
        job = {"status": "completed", "conclusion": "failure", "runner_id": 12,
               "runner_name": "Hosted Agent", "steps": [{"name": "test"}]}
        self.assertTrue(module.classify_job(job).startswith("runner steps recorded"))

    def test_queued_job_is_not_a_failure(self):
        self.assertTrue(module.classify_job({"status": "queued", "steps": []})
                        .startswith("pending"))

    def test_pagination_and_minimal_metadata(self):
        job = {"id": 3, "name": "Backend", "status": "completed", "conclusion": "failure",
               "runner_id": 0, "runner_name": "", "steps": [], "secret": "SHOULD_NOT_LEAK"}
        with patch.object(module, "api_get", return_value={"jobs": [job]}) as fetch:
            report = module.inspect_run("example/project", 42, token="fake")
        fetch.assert_called_once()
        self.assertEqual(report["pre_runner_failures"], 1)
        self.assertEqual(report["jobs_found"], 1)
        self.assertNotIn("secret", str(report))
        self.assertNotIn("SHOULD_NOT_LEAK", str(report))

    def test_reject_invalid_repository(self):
        with self.assertRaises(ValueError):
            module.inspect_run("owner/../../bad", 10, None)


if __name__ == "__main__":
    unittest.main()
